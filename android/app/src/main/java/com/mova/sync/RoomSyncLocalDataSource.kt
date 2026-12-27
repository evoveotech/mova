package com.mova.sync

import android.content.Context
import androidx.sqlite.db.SupportSQLiteDatabase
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
 *  - Mutable/day-keyed tables (`dailyMetric`, `sleepSession`, …): full
 *    re-upload each pass — rows get edited, and the server upserts on the
 *    natural key anyway.
 *
 * Mirror of iOS `GrdbSyncLocalDataSource`.
 */
class RoomSyncLocalDataSource(
    private val db: SupportSQLiteDatabase,
    private val cursors: SyncCursorStore,
) : SyncLocalDataSource {

    override suspend fun readDirtyRows(table: String, limit: Int): List<Map<String, Any?>> =
        withContext(Dispatchers.IO) {
            val mobile = SyncNameMap.mobileTable(table)
            val info = tableInfo(mobile)
            if (info.columns.isEmpty()) return@withContext emptyList()

            val watermarkColumn = info.columns.firstOrNull { it in WATERMARK_COLUMNS }
            val rows = if (info.hasSynced) {
                // Newest-first: a rate/quota-limited pass always lands the recent
                // tail before older history. Order is not load-bearing — the flag
                // drains `synced = 0` rows regardless (see iOS migration v5).
                val order = watermarkColumn?.let { " ORDER BY \"$it\" DESC" } ?: ""
                db.query("SELECT * FROM \"$mobile\" WHERE synced = 0$order LIMIT ?", arrayOf<Any>(limit))
            } else if (watermarkColumn != null) {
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
                // primary key). `IS ?` keeps the comparison NULL-safe.
                val pk = info.pkColumns
                if (pk.isEmpty()) return@withContext
                val whereClause = pk.joinToString(" AND ") { "\"$it\" IS ?" }
                for (row in rows) {
                    db.execSQL(
                        "UPDATE \"$mobile\" SET synced = 1 WHERE $whereClause",
                        pk.map { bind(row[SyncNameMap.camelToSnake(it)]) }.toTypedArray(),
                    )
                }
                return@withContext
            }

            // Watermark-driven tables are the only other kind with a cursor to
            // advance; the mutable-table full re-upload makes its own progress.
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

            for (row in rows) {
                val local = SyncNameMap.toLocalRow(row).filterKeys { it in knownSet }.toMutableMap()
                // A pulled row is by definition synced — flag it locally so the
                // next upload pass doesn't echo it straight back to the server.
                if (info.hasSynced) local["synced"] = 1L
                val keys = local.keys.sorted()
                if (keys.isEmpty()) continue
                val cols = keys.joinToString(", ") { "\"$it\"" }
                val marks = keys.joinToString(", ") { "?" }
                db.execSQL(
                    "INSERT OR REPLACE INTO \"$mobile\" ($cols) VALUES ($marks)",
                    keys.map { bind(local[it]) }.toTypedArray(),
                )
            }
        }

    // MARK: - Internals

    /** Columns that order rows by time, in preference order. `day`-keyed
     * mutable tables intentionally absent — they take the full-upload path. */
    private val WATERMARK_COLUMNS = listOf("ts", "startTs", "endTs", "takenAt", "addedAt", "capturedAt")

    private data class Column(val name: String, val pkRank: Int)

    private class TableInfo(val columns: List<String>, private val pk: List<Column>) {
        val hasSynced: Boolean get() = "synced" in columns
        /** Primary-key columns ordered by their position in the key. */
        val pkColumns: List<String> get() = pk.filter { it.pkRank > 0 }.sortedBy { it.pkRank }.map { it.name }
    }

    private fun tableInfo(mobileTable: String): TableInfo {
        val columns = mutableListOf<String>()
        val pk = mutableListOf<Column>()
        db.query("PRAGMA table_info(\"$mobileTable\")").use { c ->
            val nameIdx = c.getColumnIndex("name")
            val pkIdx = c.getColumnIndex("pk")
            while (c.moveToNext()) {
                val name = c.getString(nameIdx)
                columns.add(name)
                pk.add(Column(name, c.getInt(pkIdx)))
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

    companion object {
        /** Builds the shared Room-backed data source for the process. */
        fun create(context: Context): RoomSyncLocalDataSource =
            RoomSyncLocalDataSource(
                db = WhoopDatabase.get(context).openHelper.writableDatabase,
                cursors = SyncCursorStore(context),
            )
    }
}
