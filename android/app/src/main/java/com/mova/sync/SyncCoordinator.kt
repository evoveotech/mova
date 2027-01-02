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
    /** Spec 010 — which channel this pass syncs on. AUTO (the default)
     * resolves per pass: `GET /e2e/bundle` + [e2eDek] decide between
     * plaintext, ciphertext-with-key, and locked. Swift twin: `e2e`. */
    private val e2e: E2eMode = E2eMode.AUTO,
    /** Spec 010 — reads the device's stored DEK (keychain/encrypted-prefs).
     * Null provider = never unlocks (tests). Swift twin: `SyncAuthManager.e2eDek`. */
    private val e2eDek: () -> ByteArray? = { null },
    /** Spec 037 — the server's reported total row count for the drain meter,
     * or null when the caller didn't fetch `status()`. Only meaningful for
     * deep passes; feeds `RestoreProgressStore.begin`. Swift twin: `expectedRows`. */
    private val expectedRows: Int? = null,
    /** Spec 037 — shared drain snapshot every deep pass publishes to; null
     * opts out (tests). Swift twin: `RestoreProgressStore.shared`. */
    private val restoreProgress: RestoreProgressStore? = null,
    /** Rows-pulled callback — the controller turns it into a "Restoring your
     *  data — N" indicator during deep passes. Swift twin: `onPullProgress`. */
    private val onPullProgress: ((Int) -> Unit)? = null,
    /** spec 036 FR-18: a `status()` response the caller already fetched this pass — the
     *  controller's deep-pass restore meter makes the identical call one line above the
     *  coordinator, so a deep pass paid the request twice. null means "fetch it yourself"
     *  (light passes, failed probe). Swift twin: `knownStatus`. */
    private val knownStatus: SyncStatusResponse? = null,
) {

    /** Spec 010 — the account's encryption tier for this pass. */
    enum class E2eMode { AUTO, PLAINTEXT, LOCKED }

    /** Resolved mode — AUTO fans out to one of the three concrete outcomes. */
    private sealed interface ResolvedMode
    private object ModePlaintext : ResolvedMode
    private object ModeLocked : ResolvedMode
    private data class ModeUnlocked(val dek: ByteArray) : ResolvedMode

    /** Bundle present → unlocked when the device holds the DEK, locked
     *  otherwise; no bundle → plaintext. One GET per pass, only when needed. */
    private suspend fun resolveE2e(): ResolvedMode {
        if (e2e == E2eMode.PLAINTEXT) return ModePlaintext
        if (e2e == E2eMode.LOCKED) return ModeLocked
        http.e2eBundle().getOrThrow() ?: return ModePlaintext
        return e2eDek()?.let { ModeUnlocked(it) } ?: ModeLocked
    }

    /** A pull channel: the plaintext mirrors OR the ciphertext table, sharing
     *  cursor/upsert semantics. E2E accounts sync BOTH — the ciphertext channel
     *  carries post-opt-in rows; the plaintext channel still holds pre-opt-in
     *  history a new device must restore (FR-05). Swift twin: `PullChannel`. */
    private data class PullPage(
        val upTo: Long,
        val hasMore: Boolean,
        val rows: List<Map<String, Any?>>,
        val decodeErrors: Int,
    )

    private inner class PullChannel(
        /** Prefix on the cursor key — "" for plaintext, "e2e:" for ciphertext
         *  so the two channels track independent highwaters per table. */
        val cursorPrefix: String,
        val pull: suspend (String, Long, Int) -> PullPage,
        val pullDesc: suspend (String, Long, Int) -> PullPage,
        /** Table -> newest server_updated_at, for the hot-window bounds. */
        val tops: suspend () -> Map<String, Long>,
    )

    private fun plaintextChannel() = PullChannel(
        cursorPrefix = "",
        pull = { table, since, limit ->
            val r = http.pull(table, since, limit).getOrThrow()
            PullPage(r.upTo, r.hasMore, r.rows, 0)
        },
        pullDesc = { table, before, limit ->
            val r = http.pullDesc(table, before, limit).getOrThrow()
            PullPage(r.upTo, r.hasMore, r.rows, 0)
        },
        tops = {
            // spec 036 FR-18: reuse the status() the controller fetched for the
            // restore meter when it was handed down — one call per pass.
            (knownStatus ?: http.status().getOrThrow()).tables
                .associate { it.table to it.lastUpdatedAt }
        },
    )

    private fun e2eChannel(dek: ByteArray) = PullChannel(
        cursorPrefix = "e2e:",
        pull = { table, since, limit ->
            val r = http.pullE2e(table, since, limit).getOrThrow()
            val (rows, errs) = decodeE2eRows(table, r.rows, dek)
            PullPage(r.upTo, r.hasMore, rows, errs)
        },
        pullDesc = { table, before, limit ->
            val r = http.pullDescE2e(table, before, limit).getOrThrow()
            val (rows, errs) = decodeE2eRows(table, r.rows, dek)
            PullPage(r.upTo, r.hasMore, rows, errs)
        },
        tops = {
            http.e2eStatus().getOrThrow().tables.associate { it.table to it.lastUpdatedAt }
        },
    )

    private fun decodeE2eRows(table: String, rows: List<E2eRow>, dek: ByteArray)
        : Pair<List<Map<String, Any?>>, Int> {
        val decoded = ArrayList<Map<String, Any?>>(rows.size)
        var failures = 0
        for (row in rows) {
            val blob = runCatching { java.util.Base64.getDecoder().decode(row.d) }.getOrNull()
            val plain = blob?.let { SyncCrypto.decryptRow(table, it, dek) }
            if (plain != null) decoded.add(plain) else failures++   // tampered/foreign — dropped, never applied
        }
        return decoded to failures
    }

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

        // Spec 010 — resolve the channel BEFORE any traffic: a locked E2E
        // account must produce zero plaintext sync (FR-06/NFR-04).
        val mode = try {
            resolveE2e()
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (_: Exception) {
            return@withContext SyncSummary(emptyMap(), emptyMap(), listOf("e2e:tier-unconfirmed"))
        }
        if (mode is ModeLocked) {
            return@withContext SyncSummary(
                uploaded = emptyMap(), pulled = emptyMap(), errors = listOf(E2E_LOCKED_SENTINEL))
        }
        val dek = (mode as? ModeUnlocked)?.dek
        val channels = if (dek == null) listOf(plaintextChannel())
            else listOf(e2eChannel(dek), plaintextChannel())

        // Pull pacing tiers with the pass: deep drains at ~110 pulls/min
        // (server bucket is 120), light passes keep the gentle ~29/min.
        http.setFastPulls(deep)

        // Spec 037 — every deep pass publishes the shared drain snapshot so a
        // restore surface can observe a pass it didn't start (worker-driven
        // drains included). Light passes never touch it. Swift twin: same site.
        if (deep) restoreProgress?.begin(expectedRows ?: 0)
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
                    uploaded[table] = (uploaded[table] ?: 0) + uploadInChunks(table, rows, dek)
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
            // yesterday's rows — the ones the rings score from — and Room flows
            // rebuild the UI as they write), then the ascending drain
            // backfills the gap and skips the hot region.
            // E2E accounts run both channels per table — ciphertext first.
            for (channel in channels) {
                val hot = hotPull(pullOrder, channel, pulled, errors)
                deepPull(pullOrder, channel, pulled, errors, hot)
            }
        } else {
            // Server-side change probe before pulling: `status()` is ONE
            // request and reports each table's last write time, so a pass with
            // nothing new costs that call alone — the un-gated version issued
            // a paced pull (~2 s of radio spacing each) for all ~43 tables
            // every 30 minutes. A status failure degrades to pulling every
            // table — the pre-gate behavior — rather than skipping coverage.
            // spec 036 FR-18: per channel — e2e probes e2eStatus(), plaintext
            // reuses `knownStatus` when the controller handed it down.
            var pullBudget = LIGHT_BUDGET_PER_PASS
            for (channel in channels) {
                val tops = runCatching { channel.tops() }.getOrNull()
                for (table in lightPullTargets(pullOrder, tops) {
                        cursors.getHighwater(channel.cursorPrefix + it) }) {
                    if (pullBudget <= 0) break
                    try {
                        var since = cursors.getHighwater(channel.cursorPrefix + table)
                        var hasMore = true
                        var totalPulled = 0
                        while (hasMore && pullBudget > 0) {
                            val page = channel.pull(table, since, SyncProtocol.DEFAULT_PAGE_SIZE)
                            pullBudget--
                            if (page.decodeErrors > 0) {
                                errors.add("e2e-decode:$table:${page.decodeErrors}")
                            }
                            if (page.rows.isNotEmpty()) {
                                local.upsertPulledRows(table, page.rows)
                                totalPulled += page.rows.size
                            }
                            since = page.upTo
                            hasMore = page.hasMore
                        }
                        if (totalPulled > 0) pulled[table] = (pulled[table] ?: 0) + totalPulled
                        cursors.setHighwater(channel.cursorPrefix + table, since)
                    } catch (e: kotlinx.coroutines.CancellationException) {
                        break // pass cancelled — stop quietly, cursor persists
                    } catch (e: Exception) {
                        Log.w(TAG, "Pull failed for $table: ${e.message}")
                        errors.add("pull:${channel.cursorPrefix}$table:${e.message}")
                    }
                }
            }
        }

        if (deep) {
            restoreProgress?.finish(
                pulled = pulled.values.sum(),
                errorCount = errors.size,
                firstError = errors.firstOrNull())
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
        channel: PullChannel,
        pulled: MutableMap<String, Int>,
        errors: MutableList<String>,
    ): Map<String, Pair<Long, Long>> = coroutineScope {
        val tops = runCatching { channel.tops() }.getOrNull() ?: return@coroutineScope emptyMap()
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
                    val cursor = cursors.getHighwater(channel.cursorPrefix + table)
                    if (top <= cursor) continue   // already caught up
                    var before = Long.MAX_VALUE
                    var floor = Long.MAX_VALUE
                    var total = 0
                    var complete = false
                    var failure: String? = null
                    var decodeFailures = 0
                    for (page in 0 until HOT_PAGES_PER_TABLE) {
                        try {
                            val p = channel.pullDesc(table, before, SyncProtocol.MAX_PAGE_SIZE)
                            decodeFailures += p.decodeErrors
                            if (p.rows.isNotEmpty()) {
                                local.upsertPulledRows(table, p.rows)
                                total += p.rows.size
                                restoreProgress?.advance(p.rows.size)
                                onPullProgress?.invoke(p.rows.size)
                            }
                            floor = minOf(floor, p.upTo)
                            if (!p.hasMore || p.upTo <= cursor) {
                                complete = true  // reached the bottom / the synced region
                                break
                            }
                            if (p.upTo >= before) break  // same-second wall — drain covers the rest
                            before = p.upTo
                        } catch (e: kotlinx.coroutines.CancellationException) {
                            break
                        } catch (e: Exception) {
                            failure = "hot-pull:${channel.cursorPrefix}$table:${e.message}"
                            Log.w(TAG, "Hot pull failed for $table: ${e.message}")
                            break
                        }
                    }
                    if (decodeFailures > 0 && failure == null) {
                        failure = "e2e-decode:$table:$decodeFailures"
                    }
                    out.add(HotResult(table, total, floor, top, complete, failure))
                }
                out
            }
        }.awaitAll().flatten()
        val bounds = mutableMapOf<String, Pair<Long, Long>>()
        for (r in results) {
            if (r.pulled > 0) pulled[r.table] = (pulled[r.table] ?: 0) + r.pulled
            r.error?.let { errors.add(it) }
            if (r.complete) {
                cursors.setHighwater(channel.cursorPrefix + r.table, r.top)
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
        channel: PullChannel,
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
                    var since = cursors.getHighwater(channel.cursorPrefix + table)
                    var hasMore = true
                    var total = 0
                    var failure: String? = null
                    var decodeFailures = 0
                    while (hasMore) {
                        if (permits.getAndDecrement() <= 0) { stopped = true; break }
                        try {
                            val page = channel.pull(table, since, SyncProtocol.MAX_PAGE_SIZE)
                            decodeFailures += page.decodeErrors
                            if (page.rows.isNotEmpty()) {
                                local.upsertPulledRows(table, page.rows)
                                total += page.rows.size
                                restoreProgress?.advance(page.rows.size)
                                onPullProgress?.invoke(page.rows.size)
                            }
                            since = page.upTo
                            hasMore = page.hasMore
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
                            failure = "pull:${channel.cursorPrefix}$table:${e.message}"
                            Log.w(TAG, "Pull failed for $table: ${e.message}")
                            break
                        }
                    }
                    if (decodeFailures > 0 && failure == null) {
                        failure = "e2e-decode:$table:$decodeFailures"
                    }
                    cursors.setHighwater(channel.cursorPrefix + table, since)
                    out.add(Triple(table, total, failure))
                }
                out
            }
        }.awaitAll().flatten()
        for ((table, count, failure) in results) {
            if (count > 0) pulled[table] = (pulled[table] ?: 0) + count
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
    private suspend fun uploadInChunks(
        table: String,
        rows: List<Map<String, Any?>>,
        dek: ByteArray?,
    ): Int {
        try {
            if (dek != null) {
                // Spec 010 — blind key + ciphertext per row; the server dedups
                // on the blind key exactly as it did on natural-key columns.
                val keyCols = SyncTableKeys.NATURAL_KEYS[table] ?: emptyList()
                val envelopes = rows.map { row ->
                    val nat = SyncCrypto.canonicalNaturalKey(keyCols, row)
                        ?: throw SyncHttpException(422, "missing natural key") // can't dedup
                    val blind = SyncCrypto.blindKey(table, nat, dek)
                    val ct = SyncCrypto.encryptRow(table, row, dek)
                    E2eRow(
                        k = java.util.Base64.getEncoder().encodeToString(blind),
                        d = java.util.Base64.getEncoder().encodeToString(ct))
                }
                return http.uploadE2e(table, envelopes).getOrThrow()
            }
            return http.upload(SyncUploadRequest(table, rows)).getOrThrow().inserted
        } catch (e: SyncHttpException) {
            if (e.code == 413 && rows.size > 1 && e.message?.contains("quota", ignoreCase = true) != true) {
                val mid = rows.size / 2
                return uploadInChunks(table, rows.subList(0, mid), dek) +
                    uploadInChunks(table, rows.subList(mid, rows.size), dek)
            }
            throw e
        }
    }

    companion object {
        private const val TAG = "SyncCoordinator"

        /** Spec 010 — sentinel error entry the controller maps to its
         *  `e2eLocked` surface: a locked account produces zero sync traffic,
         *  not a plaintext fallback (FR-06 / NFR-04). Swift twin:
         *  `e2eLockedSentinel`. */
        const val E2E_LOCKED_SENTINEL = "e2e:locked"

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

    /** Spec 035 — per-stream status: does the table hold rows/edits the next
     * pass would upload? Mirrors [readDirtyRows]' taxonomy (`synced` flag,
     * watermark, mutable); status-only, never called mid-pass. */
    suspend fun hasUnsyncedRows(table: String): Boolean
}
