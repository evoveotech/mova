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
 *  - Append tables (anything with a `ts`/`startTs` column): watermark upload —
 *    only rows newer than the last uploaded timestamp.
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
            val columns = tableColumns(mobile)
            if (columns.isEmpty()) return@withContext emptyList()

            val watermarkColumn = columns.firstOrNull { it in WATERMARK_COLUMNS }
            val rows = if (watermarkColumn != null) {
                db.query(
                    "SELECT * FROM \"$mobile\" WHERE \"$watermarkColumn\" > ? ORDER BY \"$watermarkColumn\" LIMIT ?",
                    arrayOf<Any>(cursors.getUploadWatermark(table), limit),
                )
            } else {
                db.query("SELECT * FROM \"$mobile\" LIMIT ?", arrayOf<Any>(limit))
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
            val watermarkColumn = tableColumns(mobile).firstOrNull { it in WATERMARK_COLUMNS } ?: return@withContext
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
            val known = tableColumns(mobile)
            if (known.isEmpty()) return@withContext
            val knownSet = known.toSet()

            for (row in rows) {
                val local = SyncNameMap.toLocalRow(row).filterKeys { it in knownSet }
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

    private fun tableColumns(mobileTable: String): List<String> {
        val out = mutableListOf<String>()
        db.query("PRAGMA table_info(\"$mobileTable\")").use { c ->
            val nameIdx = c.getColumnIndex("name")
            while (c.moveToNext()) out.add(c.getString(nameIdx))
        }
        return out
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
