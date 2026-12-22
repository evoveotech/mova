package com.mova.sync

import android.util.Log
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Orchestrates two-way hosted sync: uploads local changes and pulls server
 * changes for each syncable table. Runs in an independent background job and
 * must never delay or interfere with the BLE strap sync path (the #1314
 * precedent). The local SQLite store remains authoritative; the server is a
 * secondary copy.
 *
 * The coordinator is table-agnostic: it delegates row reading/writing to a
 * [SyncLocalDataSource] that the app's existing data layer implements. This
 * keeps the sync client decoupled from the Room schema and avoids duplicating
 * DAO logic.
 */
class SyncCoordinator(
    private val http: SyncHttpClient,
    private val cursors: SyncCursorStore,
    private val local: SyncLocalDataSource,
) {

    /**
     * Runs one full sync pass: upload local changes for all syncable tables,
     * then pull server changes. Returns a summary. Failures on individual
     * tables are logged and skipped — one table's failure must not block the
     * others.
     */
    suspend fun syncOnce(): SyncSummary = withContext(Dispatchers.IO) {
        val uploaded = mutableMapOf<String, Int>()
        val pulled = mutableMapOf<String, Int>()
        val errors = mutableListOf<String>()

        // == Upload phase: push local changes to the server ==
        for (table in SyncStreams.ALL) {
            try {
                val rows = local.readDirtyRows(table, SyncProtocol.MAX_BATCH_SIZE)
                if (rows.isNotEmpty()) {
                    var totalInserted = 0
                    rows.chunked(SyncProtocol.MAX_BATCH_SIZE).forEach { batch ->
                        val resp = http.upload(SyncUploadRequest(table, batch)).getOrThrow()
                        totalInserted += resp.inserted
                    }
                    uploaded[table] = totalInserted
                    local.markSynced(table, rows)
                }
            } catch (e: Exception) {
                Log.w(TAG, "Upload failed for $table: ${e.message}")
                errors.add("upload:$table:${e.message}")
            }
        }

        // == Pull phase: pull server changes since the last highwater ==
        for (table in SyncStreams.ALL) {
            try {
                var since = cursors.getHighwater(table)
                var hasMore = true
                var totalPulled = 0
                while (hasMore) {
                    val resp = http.pull(table, since, SyncProtocol.DEFAULT_PAGE_SIZE).getOrThrow()
                    if (resp.rows.isNotEmpty()) {
                        local.upsertPulledRows(table, resp.rows)
                        totalPulled += resp.rows.size
                    }
                    since = resp.upTo
                    hasMore = resp.hasMore
                }
                if (totalPulled > 0) pulled[table] = totalPulled
                cursors.setHighwater(table, since)
            } catch (e: Exception) {
                Log.w(TAG, "Pull failed for $table: ${e.message}")
                errors.add("pull:$table:${e.message}")
            }
        }

        SyncSummary(uploaded = uploaded, pulled = pulled, errors = errors)
    }

    companion object {
        private const val TAG = "SyncCoordinator"
    }
}

data class SyncSummary(
    val uploaded: Map<String, Int>,
    val pulled: Map<String, Int>,
    val errors: List<String>,
) {
    val success: Boolean get() = errors.isEmpty()
}

/**
 * Process-wide in-flight flag for a hosted-sync pass. The periodic worker and
 * a manual "Sync now" can legitimately coincide; a second caller skips rather
 * than double-uploading (the server dedups regardless — this saves the radio
 * work, not correctness). Swift twin: `HostedSyncStore.passInFlight`.
 */
object SyncPassGate {
    private val inFlight = java.util.concurrent.atomic.AtomicBoolean(false)
    fun tryAcquire(): Boolean = inFlight.compareAndSet(false, true)
    fun release() = inFlight.set(false)
}

/**
 * Abstraction over the local data layer (Room). The app's existing
 * [com.mova.data.WhoopRepository] implements this so the sync client stays
 * decoupled from the Room schema and DAO specifics.
 */
interface SyncLocalDataSource {
    /** Reads rows that need uploading (dirty, not yet synced) for the table. */
    suspend fun readDirtyRows(table: String, limit: Int): List<Map<String, Any?>>

    /** Marks the given rows as synced (so they are not re-uploaded). */
    suspend fun markSynced(table: String, rows: List<Map<String, Any?>>)

    /** Upserts server-pulled rows into the local store (local stays authoritative). */
    suspend fun upsertPulledRows(table: String, rows: List<Map<String, Any?>>)
}
