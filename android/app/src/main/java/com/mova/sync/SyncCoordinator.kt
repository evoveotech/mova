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
     * Runs one sync pass: upload local changes for all syncable tables,
     * then pull server changes. `deep` tiers the request budget — callers on
     * battery pass `false` (newest tail only); external power or an explicit
     * user tap pass `true` and drain the backlog. Failures on individual
     * tables are logged and skipped — one table's failure must not block the
     * others. Swift twin: `SyncCoordinator.syncOnce(deep:)`.
     */
    suspend fun syncOnce(deep: Boolean): SyncSummary = withContext(Dispatchers.IO) {
        val uploaded = mutableMapOf<String, Int>()
        val pulled = mutableMapOf<String, Int>()
        val errors = mutableListOf<String>()

        // == Upload phase: push local changes to the server ==
        // Round-robin one batch per table first — `readDirtyRows` returns the
        // newest dirty rows, so pass one lands the recent tail of EVERY table.
        // Remaining budget then drains the biggest backlogs; the periodic
        // worker cadence is the slow background backfill for old history.
        // Mutable tables re-upload their full (capped) snapshot each read, so
        // they get one batch per pass — looping them would just resend the
        // same slice and burn budget.
        var uploadBudget = if (deep) DEEP_UPLOADS_PER_PASS else LIGHT_BUDGET_PER_PASS
        val pending = SyncStreams.ALL.toMutableSet()
        while (uploadBudget > 0 && pending.isNotEmpty()) {
            var progressed = false
            for (table in SyncStreams.ALL) {
                if (table !in pending || uploadBudget <= 0) continue
                try {
                    val rows = local.readDirtyRows(table, SyncProtocol.MAX_BATCH_SIZE)
                    if (rows.isEmpty() || table in SyncStreams.MUTABLE) {
                        pending.remove(table)
                    }
                    if (rows.isEmpty()) continue
                    uploaded[table] = (uploaded[table] ?: 0) + uploadInChunks(table, rows)
                    uploadBudget--
                    local.markSynced(table, rows)
                    progressed = true
                    if (rows.size < SyncProtocol.MAX_BATCH_SIZE) {
                        pending.remove(table) // short read — table drained
                    }
                } catch (e: kotlinx.coroutines.CancellationException) {
                    uploadBudget = 0 // pass cancelled — stop quietly, stay dirty
                    break
                } catch (e: Exception) {
                    Log.w(TAG, "Upload failed for $table: ${e.message}")
                    errors.add("upload:$table:${e.message}")
                    pending.remove(table) // don't retry a failing table this pass
                }
            }
            if (!progressed) break
        }

        // == Pull phase: pull server changes since the last highwater ==
        // Bounded like the upload phase — the cursor persists, so a large
        // server-side backlog drains across passes instead of one pass
        // hammering the pull bucket (and the app's radio) for minutes.
        var pullBudget = if (deep) DEEP_PULLS_PER_PASS else LIGHT_BUDGET_PER_PASS
        for (table in SyncStreams.ALL) {
            if (pullBudget <= 0) break
            try {
                var since = cursors.getHighwater(table)
                var hasMore = true
                var totalPulled = 0
                while (hasMore && pullBudget > 0) {
                    val resp = http.pull(table, since, SyncProtocol.DEFAULT_PAGE_SIZE).getOrThrow()
                    pullBudget--
                    if (resp.rows.isNotEmpty()) {
                        local.upsertPulledRows(table, resp.rows)
                        totalPulled += resp.rows.size
                    }
                    since = resp.upTo
                    hasMore = resp.hasMore
                }
                if (totalPulled > 0) pulled[table] = totalPulled
                cursors.setHighwater(table, since)
            } catch (e: kotlinx.coroutines.CancellationException) {
                break // pass cancelled — stop quietly, cursor persists
            } catch (e: Exception) {
                Log.w(TAG, "Pull failed for $table: ${e.message}")
                errors.add("pull:$table:${e.message}")
            }
        }

        SyncSummary(uploaded = uploaded, pulled = pulled, errors = errors)
    }

    /**
     * Uploads one batch, halving recursively when the server rejects the body
     * as too large (HTTP 413 — `SYNC_MAX_UPLOAD_BYTES`, 4MB). Chunking by row
     * count alone lets a wide table (waveform/raw-sample rows) build a body
     * over the cap — without splitting that table 413s on EVERY pass and its
     * rows never reach the server. A 413 from the per-user row quota
     * (`QUOTA_EXCEEDED`) is a policy rejection, not a size problem — splitting
     * can't help it, so it propagates.
     * Swift twin: `SyncCoordinator.uploadInChunks`.
     */
    private suspend fun uploadInChunks(table: String, rows: List<Map<String, Any?>>): Int {
        try {
            return http.upload(SyncUploadRequest(table, rows)).getOrThrow().inserted
        } catch (e: SyncHttpException) {
            if (e.code == 413 && rows.size > 1 && e.message?.contains("quota", ignoreCase = true) != true) {
                val mid = rows.size / 2
                return uploadInChunks(table, rows.subList(0, mid)) +
                    uploadInChunks(table, rows.subList(mid, rows.size))
            }
            throw e
        }
    }

    companion object {
        private const val TAG = "SyncCoordinator"

        /** Per-pass request ceilings, tiered by power state — the enterprise
         *  "back up while charging" pattern. A `deep` pass (external power)
         *  drains the historical backlog; a light pass (battery) ships only the
         *  newest batch/page per table — one round-robin lap — so a sync on
         *  battery is a handful of spaced requests, not a sustained radio
         *  session. Swift twin: `SyncCoordinator`'s deep/light budgets. */
        private const val DEEP_UPLOADS_PER_PASS = 40
        private const val DEEP_PULLS_PER_PASS = 30
        private val LIGHT_BUDGET_PER_PASS get() = SyncStreams.ALL.size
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
