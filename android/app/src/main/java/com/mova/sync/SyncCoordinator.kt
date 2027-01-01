package com.mova.sync

import android.util.Log
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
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
    /** Rows-pulled callback — the controller turns it into a "Restoring your
     *  data — N" indicator during deep passes. Swift twin: `onPullProgress`. */
    private val onPullProgress: ((Int) -> Unit)? = null,
    /** spec 036 FR-18: a `status()` response the caller already fetched this pass — the
     *  controller's deep-pass restore meter makes the identical call one line above the
     *  coordinator, so a deep pass paid the request twice. null means "fetch it yourself"
     *  (light passes, failed probe). Swift twin: `knownStatus`. */
    private val knownStatus: SyncStatusResponse? = null,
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

        // Pull pacing tiers with the pass: deep drains at ~110 pulls/min
        // (server bucket is 120), light passes keep the gentle ~29/min.
        http.setFastPulls(deep)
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
        // Order is restore-priority, not the wire list: the small user-visible
        // tables (daily_metric, sleep_session, journal…) land first so the UI
        // lights up within seconds, then the high-frequency sensor bulk
        // backfills. Light passes stay a sequential round-robin; deep passes
        // drain across a worker pool — the cursor persists, so a pass that
        // hits the budget cap resumes cleanly on the next pass.
        val pullOrder = SyncStreams.MUTABLE + SyncStreams.APPEND
        if (deep) {
            // Hot window first: each table's NEWEST pages land (today's and
            // yesterday's rows — what the rings score from — and Room flows
            // rebuild the UI as they write), then the ascending drain
            // backfills the gap and skips the hot region.
            val hot = hotPull(pullOrder, pulled, errors)
            deepPull(pullOrder, pulled, errors, hot)
        } else {
            // Server-side change probe before pulling: `status()` is ONE
            // request and reports each table's last write time, so a pass with
            // nothing new costs that call alone — the un-gated version issued
            // a paced pull (~2 s of radio spacing each) for all ~43 tables
            // every 30 minutes. A status failure degrades to pulling every
            // table — the pre-gate behavior — rather than skipping coverage.
            val tops = (knownStatus ?: http.status().getOrNull())
                ?.tables?.associate { it.table to it.lastUpdatedAt }
            var pullBudget = LIGHT_BUDGET_PER_PASS
            for (table in lightPullTargets(pullOrder, tops) { cursors.getHighwater(it) }) {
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
        }

        SyncSummary(uploaded = uploaded, pulled = pulled, errors = errors)
    }

    /** Restore "hot window": pulls every backloged table NEWEST-FIRST
     *  (`order=desc`, bounded pages) so the freshest rows — the ones the
     *  rings score — land within seconds instead of after the full crawl.
     *  Returns per-table (floor, top) for tables the hot pass only partially
     *  covered: the ascending drain then runs cursor→floor and jumps to
     *  `top`. Tables the hot pass covered entirely have their cursor pushed
     *  to `top` here so the drain skips them outright. Nothing is skipped
     *  permanently — coverage stays contiguous because `before` paging is
     *  inclusive at the boundary second. Swift twin: `SyncCoordinator.hotPull`. */
    private suspend fun hotPull(
        order: List<String>,
        pulled: MutableMap<String, Int>,
        errors: MutableList<String>,
    ): Map<String, Pair<Long, Long>> = coroutineScope {
        val status = knownStatus ?: http.status().getOrNull() ?: return@coroutineScope emptyMap()
        val tops = status.tables.associate { it.table to it.lastUpdatedAt }
        val lanes = List(PULL_LANES) { lane ->
            order.filterIndexed { i, _ -> i % PULL_LANES == lane }
        }
        data class HotResult(val table: String, val pulled: Int, val floor: Long,
                             val top: Long, val complete: Boolean, val error: String?)
        val results = lanes.map { lane ->
            async {
                val out = mutableListOf<HotResult>()
                for (table in lane) {
                    val top = tops[table] ?: continue
                    val cursor = cursors.getHighwater(table)
                    if (top <= cursor) continue   // already caught up
                    var before = Long.MAX_VALUE
                    var floor = Long.MAX_VALUE
                    var total = 0
                    var complete = false
                    var failure: String? = null
                    for (page in 0 until HOT_PAGES_PER_TABLE) {
                        try {
                            val resp = http.pullDesc(table, before, SyncProtocol.MAX_PAGE_SIZE).getOrThrow()
                            if (resp.rows.isNotEmpty()) {
                                local.upsertPulledRows(table, resp.rows)
                                total += resp.rows.size
                                onPullProgress?.invoke(resp.rows.size)
                            }
                            floor = minOf(floor, resp.upTo)
                            if (!resp.hasMore || resp.upTo <= cursor) {
                                complete = true  // reached the bottom / the synced region
                                break
                            }
                            if (resp.upTo >= before) break  // same-second wall — drain covers the rest
                            before = resp.upTo
                        } catch (e: kotlinx.coroutines.CancellationException) {
                            break
                        } catch (e: Exception) {
                            failure = "hot-pull:$table:${e.message}"
                            Log.w(TAG, "Hot pull failed for $table: ${e.message}")
                            break
                        }
                    }
                    out.add(HotResult(table, total, floor, top, complete, failure))
                }
                out
            }
        }.awaitAll().flatten()
        val bounds = mutableMapOf<String, Pair<Long, Long>>()
        for (r in results) {
            if (r.pulled > 0) pulled[r.table] = r.pulled
            r.error?.let { errors.add(it) }
            if (r.complete) {
                cursors.setHighwater(r.table, r.top)
            } else if (r.floor < Long.MAX_VALUE) {
                bounds[r.table] = r.floor to r.top
            }
        }
        bounds
    }

    /** Deep-pass pull: [PULL_LANES] workers, each draining a round-robin slice
     *  of [order] at `MAX_PAGE_SIZE`, drawing pages from a shared budget so a
     *  lane that finishes early frees room for the giant tables. Per-table
     *  results are merged after the group so `pulled`/`errors` stay on the
     *  caller's context. `hot` carries the hot-window bounds: a lane that
     *  ascends to `floor` jumps its cursor to `top` instead of re-pulling
     *  the region the hot pass already applied.
     *  Swift twin: `SyncCoordinator.deepPull`. */
    private suspend fun deepPull(
        order: List<String>,
        pulled: MutableMap<String, Int>,
        errors: MutableList<String>,
        hot: Map<String, Pair<Long, Long>> = emptyMap(),
    ) = coroutineScope {
        val permits = java.util.concurrent.atomic.AtomicInteger(DEEP_PULLS_PER_PASS)
        val lanes = List(PULL_LANES) { lane ->
            order.filterIndexed { i, _ -> i % PULL_LANES == lane }
        }
        val results = lanes.map { lane ->
            async {
                val out = mutableListOf<Triple<String, Int, String?>>()
                var stopped = false
                for (table in lane) {
                    if (stopped) break
                    var since = cursors.getHighwater(table)
                    var hasMore = true
                    var total = 0
                    var failure: String? = null
                    while (hasMore) {
                        if (permits.getAndDecrement() <= 0) { stopped = true; break }
                        try {
                            val resp = http.pull(table, since, SyncProtocol.MAX_PAGE_SIZE).getOrThrow()
                            if (resp.rows.isNotEmpty()) {
                                local.upsertPulledRows(table, resp.rows)
                                total += resp.rows.size
                                onPullProgress?.invoke(resp.rows.size)
                            }
                            since = resp.upTo
                            hasMore = resp.hasMore
                            hot[table]?.let { (floor, top) ->
                                if (since >= floor) {
                                    since = top   // hot pass owns [floor, top]
                                    hasMore = false
                                }
                            }
                        } catch (e: kotlinx.coroutines.CancellationException) {
                            stopped = true // pass cancelled — cursor persists below
                            break
                        } catch (e: Exception) {
                            failure = "pull:$table:${e.message}"
                            Log.w(TAG, "Pull failed for $table: ${e.message}")
                            break
                        }
                    }
                    cursors.setHighwater(table, since)
                    out.add(Triple(table, total, failure))
                }
                out
            }
        }.awaitAll().flatten()
        for ((table, count, failure) in results) {
            if (count > 0) pulled[table] = count
            failure?.let { errors.add(it) }
        }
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
        private const val DEEP_UPLOADS_PER_PASS = 160
        /** Backstop, not a slice: 400 pages × 5,000 rows drains ~2M rows in
         *  one pass (a full account restore) instead of the ~50 passes the
         *  old 30-page cap implied. Swift twin: `deepPullsPerPass`. */
        private const val DEEP_PULLS_PER_PASS = 400
        private val LIGHT_BUDGET_PER_PASS get() = SyncStreams.ALL.size
        /** Parallel pull lanes for a deep pass. Pages of one table are
         *  sequential (the `since`→`upTo` cursor is ordered), so concurrency
         *  is across tables only. Swift twin: `pullLanes`. */
        private const val PULL_LANES = 4
        /** Hot-window cap per table: ~8 × 5,000 newest rows land before the
         *  backlog drain so the rings (today/yesterday) light up within the
         *  first minute of a restore. Swift twin: `hotPagesPerTable`. */
        private const val HOT_PAGES_PER_TABLE = 8

        /** The light pass's pull set: when `status()` answered ([tops] non-null),
         *  only tables whose server `lastUpdatedAt` is newer than the pulled
         *  highwater have anything to fetch — the same comparison `hotPull`
         *  applies (`top > cursor`). `tops == null` means the probe failed, and
         *  the pass pulls everything it would have before the gate existed.
         *  Extracted so the gating decision is unit-testable without HTTP.
         *  Swift twin: `SyncCoordinator.lightPullTargets`. */
        internal fun lightPullTargets(
            order: List<String>,
            tops: Map<String, Long>?,
            highwaterOf: (String) -> Long,
        ): List<String> =
            if (tops == null) order else order.filter { (tops[it] ?: 0L) > highwaterOf(it) }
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
