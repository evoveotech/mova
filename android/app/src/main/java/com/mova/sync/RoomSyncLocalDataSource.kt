package com.mova.sync

import android.content.Context
import androidx.sqlite.db.SupportSQLiteDatabase
import androidx.sqlite.db.SupportSQLiteStatement
import com.mova.data.WhoopDatabase
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Generic [SyncLocalDataSource] over the on-device Room/SQLite database. The
 * server mirrors the mobile schema with snake_case names, so bridging is
 * mechanical: [SyncNameMap] converts names, `PRAGMA table_info` whitelists
 * columns to whatever actually exists locally (schema drift safe), and
 * `INSERT OR REPLACE` upserts on the mirrored natural keys.
 *
 * Upload strategy:
 *  - Tables with a `synced` flag (the stream tables, e.g. `hrSample`): drain
 *    `WHERE synced = 0` — the flag the Room schema carries for exactly this.
 *    Rows pulled from the server land `synced = 1` so they never echo back.
 *  - Other append tables (a `ts`/`startTs` column but no `synced`): watermark
 *    upload — only rows newer than the last uploaded timestamp.
 *  - Declared-mutable tables (`SyncStreams.MUTABLE`): full re-upload each
 *    pass, even when they carry a ts-shaped column — rows get edited, and
 *    the server upserts on the natural key anyway.
 *
 * Mirror of iOS `GrdbSyncLocalDataSource`.
 */
class RoomSyncLocalDataSource(
    private val db: SupportSQLiteDatabase,
    private val cursors: SyncCursorStore,
) : SyncLocalDataSource {

    /** Memoized `PRAGMA table_info` per mobile table — the schema is fixed once Room has
     * opened the database (migrations run at open), and the PRAGMA was being run once per
     * table per pass. Keyed on the post-mapping local name. */
    private val infoCache = java.util.concurrent.ConcurrentHashMap<String, TableInfo>()

    override suspend fun readDirtyRows(table: String, limit: Int): List<Map<String, Any?>> =
        withContext(Dispatchers.IO) {
            val mobile = SyncNameMap.mobileTable(table)
            val info = tableInfo(mobile)
            if (info.columns.isEmpty()) return@withContext emptyList()

            // Declared-mutable tables skip the watermark path even when they
            // carry a ts-shaped column (sleepSession.startTs, workout.startTs,
            // liftSet.endTs, labMarker.takenAt): rows get EDITED, and a
            // watermark only ever ships rows newer than last time, so an
            // edited yesterday would silently never re-upload.
            val isMutable = table in SyncStreams.MUTABLE
            val watermarkColumn = info.columns.firstOrNull { it in WATERMARK_COLUMNS }
            val rows = if (info.hasSynced) {
                // Newest-first: a rate/quota-limited pass always lands the recent
                // tail before older history. Order is not load-bearing — the flag
                // drains `synced = 0` rows regardless (see iOS migration v5).
                val order = watermarkColumn?.let { " ORDER BY \"$it\" DESC" } ?: ""
                db.query("SELECT * FROM \"$mobile\" WHERE synced = 0$order LIMIT ?", arrayOf<Any>(limit))
            } else if (!isMutable && watermarkColumn != null) {
                db.query(
                    "SELECT * FROM \"$mobile\" WHERE \"$watermarkColumn\" > ? ORDER BY \"$watermarkColumn\" LIMIT ?",
                    arrayOf<Any>(cursors.getUploadWatermark(table), limit),
                )
            } else {
                // Mutable/day-keyed table: newest-first where a day key exists,
                // so a capped read still covers the recent days instead of an
                // arbitrary insertion-order slice.
                val order = if ("day" in info.columns) " ORDER BY \"day\" DESC" else ""
                db.query("SELECT * FROM \"$mobile\"$order LIMIT ?", arrayOf<Any>(limit))
            }
            rows.use { cursor ->
                val out = mutableListOf<Map<String, Any?>>()
                while (cursor.moveToNext()) out.add(SyncNameMap.toWireRow(readRow(cursor)))
                out
            }
        }

    override suspend fun markSynced(table: String, rows: List<Map<String, Any?>>) =
        withContext(Dispatchers.IO) {
            val mobile = SyncNameMap.mobileTable(table)
            val info = tableInfo(mobile)

            if (info.hasSynced) {
                // Flip the dirty flag on exactly the uploaded rows (matched by
                // primary key). Rows whose pk args are all non-NULL go through a
                // chunked `IN (VALUES …)` update — one statement per ~300 rows
                // instead of one per uploaded row; a NULL pk arg keeps the old
                // per-row `IS ?` path, which `IN` equality can't express (`IS`
                // is NULL-safe, `=`/`IN` never match NULL). One transaction for
                // the whole batch — mirrors iOS's dbWriter.write and replaces a
                // per-row autocommit fsync with one.
                val pk = info.pkColumns
                if (pk.isEmpty()) return@withContext
                val tuples = mutableListOf<Array<Any?>>()
                val nullArgRows = mutableListOf<Map<String, Any?>>()
                for (row in rows) {
                    val args = pk.map { bind(row[SyncNameMap.camelToSnake(it)]) }.toTypedArray()
                    if (args.any { it == null }) nullArgRows.add(row) else tuples.add(args)
                }
                val lhs = pk.joinToString(", ", "(", ")") { "\"$it\"" }
                db.withTransaction {
                    // SQLITE_MAX_VARIABLE_NUMBER is 999 on the oldest supported
                    // builds; keep the bound-variable count under it.
                    val chunkSize = maxOf(1, 900 / pk.size)
                    var index = 0
                    while (index < tuples.size) {
                        val chunk = tuples.subList(index, minOf(index + chunkSize, tuples.size))
                        val marks = chunk.joinToString(",") { "(" + it.joinToString(",") { "?" } + ")" }
                        db.execSQL(
                            "UPDATE \"$mobile\" SET synced = 1 WHERE $lhs IN (VALUES $marks)",
                            chunk.flatMap { it.toList() }.toTypedArray(),
                        )
                        index += chunkSize
                    }
                    if (nullArgRows.isNotEmpty()) {
                        val whereClause = pk.joinToString(" AND ") { "\"$it\" IS ?" }
                        for (row in nullArgRows) {
                            db.execSQL(
                                "UPDATE \"$mobile\" SET synced = 1 WHERE $whereClause",
                                pk.map { bind(row[SyncNameMap.camelToSnake(it)]) }.toTypedArray(),
                            )
                        }
                    }
                }
                return@withContext
            }

            // Watermark-driven append streams are the only other kind with a
            // cursor to advance; declared-mutable tables take the full-upload
            // path above, so no watermark applies to them.
            if (table in SyncStreams.MUTABLE) return@withContext
            val watermarkColumn = info.columns.firstOrNull { it in WATERMARK_COLUMNS } ?: return@withContext
            val wire = SyncNameMap.camelToSnake(watermarkColumn)
            var max = cursors.getUploadWatermark(table)
            for (row in rows) {
                val v = (row[wire] as? Number)?.toLong() ?: continue
                if (v > max) max = v
            }
            cursors.setUploadWatermark(table, max)
        }

    override suspend fun upsertPulledRows(table: String, rows: List<Map<String, Any?>>) =
        withContext(Dispatchers.IO) {
            val mobile = SyncNameMap.mobileTable(table)
            val info = tableInfo(mobile)
            if (info.columns.isEmpty()) return@withContext
            val knownSet = info.columns.toSet()

            // One transaction for the batch (mirrors iOS's dbWriter.write):
            // per-row execSQL was a per-row autocommit fsync. Statements are
            // compiled once per distinct column signature — pulled rows share
            // one shape — instead of one sqlite3_prepare per row.
            db.withTransaction {
                val statements = mutableMapOf<String, SupportSQLiteStatement>()
                try {
                    for (row in rows) {
                        val local = SyncNameMap.toLocalRow(row).filterKeys { it in knownSet }.toMutableMap()
                        // BYTEA columns arrive as base64 strings — decode them back
                        // to ByteArray for the local BLOB column or the row would
                        // store the encoded text (invisible TEXT-in-BLOB corruption).
                        for (key in local.keys) {
                            val s = local[key] as? String ?: continue
                            if (info.isBlob(key)) {
                                local[key] = runCatching {
                                    java.util.Base64.getDecoder().decode(s)
                                }.getOrNull()
                            }
                        }
                        // A pulled row is by definition synced — flag it locally so the
                        // next upload pass doesn't echo it straight back to the server.
                        if (info.hasSynced) local["synced"] = 1L
                        val keys = local.keys.sorted()
                        if (keys.isEmpty()) continue
                        val cols = keys.joinToString(", ") { "\"$it\"" }
                        val marks = keys.joinToString(", ") { "?" }
                        val sql = "INSERT OR REPLACE INTO \"$mobile\" ($cols) VALUES ($marks)"
                        val stmt = statements.getOrPut(sql) { db.compileStatement(sql) }
                        stmt.clearBindings()
                        for ((i, key) in keys.withIndex()) bindTo(stmt, i + 1, local[key])
                        stmt.executeInsert()
                    }
                } finally {
                    statements.values.forEach { it.close() }
                }
            }
        }

    /** Spec 035 — `hasUnsyncedRows` mirrors the upload taxonomy above:
     * `synced`-flag tables → any unflipped row (LIMIT 1 — the column carries
     * no index, but this is the same scan the upload drain already runs);
     * watermark append tables → local max past the upload watermark.
     * Declared-mutable → false: Android re-uploads mutables fully every pass
     * and keeps no dirty-stamp twin (iOS uses `isMutableDirty`), so "pending"
     * for them is unknowable and always resolves on the next pass. Pulled
     * rows land `synced = 1`, so server data never counts as unsent. */
    override suspend fun hasUnsyncedRows(table: String): Boolean =
        withContext(Dispatchers.IO) {
            val mobile = SyncNameMap.mobileTable(table)
            val info = tableInfo(mobile)
            if (info.columns.isEmpty()) return@withContext false
            if (info.hasSynced) {
                db.query("SELECT 1 FROM \"$mobile\" WHERE synced = 0 LIMIT 1")
                    .use { it.moveToNext() }
            } else if (table in SyncStreams.MUTABLE) {
                false
            } else {
                val watermarkColumn = info.columns.firstOrNull { it in WATERMARK_COLUMNS }
                    ?: return@withContext false
                val maxTs = db.query("SELECT MAX(\"$watermarkColumn\") FROM \"$mobile\"")
                    .use { if (it.moveToFirst() && !it.isNull(0)) it.getLong(0) else 0L }
                maxTs > cursors.getUploadWatermark(table)
            }
        }

    // MARK: - Internals

    /** Columns that order rows by time, in preference order. `day`-keyed
     * mutable tables intentionally absent — they take the full-upload path.
     * `addedAt` is absent too: the only syncable table carrying it is
     * `pairedDevice`, a mutable registry whose status/nickname/lastSeenAt
     * edits must re-upload — a watermark on it would only ever ship new rows. */
    private val WATERMARK_COLUMNS = listOf("ts", "startTs", "endTs", "takenAt", "capturedAt")

    private data class Column(val name: String, val pkRank: Int, val type: String)

    private class TableInfo(val columns: List<String>, private val pk: List<Column>) {
        val hasSynced: Boolean get() = "synced" in columns
        /** Primary-key columns ordered by their position in the key. */
        val pkColumns: List<String> get() = pk.filter { it.pkRank > 0 }.sortedBy { it.pkRank }.map { it.name }
        /** True when the column's declared affinity is BLOB — pulled BYTEA
         * payloads arrive base64-encoded and must decode back to bytes. */
        fun isBlob(name: String): Boolean =
            pk.any { it.name == name && it.type.uppercase().contains("BLOB") }
    }

    private fun tableInfo(mobileTable: String): TableInfo =
        infoCache[mobileTable] ?: computeTableInfo(mobileTable).also { infoCache[mobileTable] = it }

    private fun computeTableInfo(mobileTable: String): TableInfo {
        val columns = mutableListOf<String>()
        val pk = mutableListOf<Column>()
        db.query("PRAGMA table_info(\"$mobileTable\")").use { c ->
            val nameIdx = c.getColumnIndex("name")
            val typeIdx = c.getColumnIndex("type")
            val pkIdx = c.getColumnIndex("pk")
            while (c.moveToNext()) {
                val name = c.getString(nameIdx)
                columns.add(name)
                pk.add(Column(name, c.getInt(pkIdx), c.getString(typeIdx) ?: ""))
            }
        }
        return TableInfo(columns, pk)
    }

    private fun readRow(cursor: android.database.Cursor): Map<String, Any?> {
        val row = mutableMapOf<String, Any?>()
        for (i in 0 until cursor.columnCount) {
            row[cursor.getColumnName(i)] = when (cursor.getType(i)) {
                android.database.Cursor.FIELD_TYPE_INTEGER -> cursor.getLong(i)
                android.database.Cursor.FIELD_TYPE_FLOAT -> cursor.getDouble(i)
                android.database.Cursor.FIELD_TYPE_STRING -> cursor.getString(i)
                android.database.Cursor.FIELD_TYPE_BLOB -> cursor.getBlob(i)
                else -> null
            }
        }
        return row
    }

    private fun bind(value: Any?): Any? = when (value) {
        null -> null
        is Boolean -> if (value) 1L else 0L
        is Number -> value
        is String -> value
        is ByteArray -> value
        else -> value.toString()
    }

    private fun bindTo(stmt: SupportSQLiteStatement, index: Int, value: Any?) {
        when (val v = bind(value)) {
            null -> stmt.bindNull(index)
            is Long -> stmt.bindLong(index, v)
            is Int -> stmt.bindLong(index, v.toLong())
            is Short -> stmt.bindLong(index, v.toLong())
            is Byte -> stmt.bindLong(index, v.toLong())
            is Double -> stmt.bindDouble(index, v)
            is Float -> stmt.bindDouble(index, v.toDouble())
            is String -> stmt.bindString(index, v)
            is ByteArray -> stmt.bindBlob(index, v)
            else -> stmt.bindString(index, v.toString())
        }
    }

    /** `beginTransaction` when the shared connection isn't already inside one —
     * mirrors iOS's `dbWriter.write` wrapping each sync-store batch. */
    private inline fun <T> SupportSQLiteDatabase.withTransaction(block: () -> T): T {
        if (inTransaction()) return block()
        beginTransactionNonExclusive()
        try {
            val result = block()
            setTransactionSuccessful()
            return result
        } finally {
            endTransaction()
        }
    }

    companion object {
        /** Builds the shared Room-backed data source for the process. */
        fun create(context: Context): RoomSyncLocalDataSource =
            RoomSyncLocalDataSource(
                db = WhoopDatabase.get(context).openHelper.writableDatabase,
                cursors = SyncCursorStore(context),
            )
    }
}
