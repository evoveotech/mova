package com.mova.analytics

import com.mova.data.GravitySample
import com.mova.data.HrSample
import com.mova.data.OuraRespScale
import com.mova.data.RespSample
import com.mova.data.RrInterval
import com.mova.data.SleepSession
import com.mova.data.StepSample
import com.mova.data.WhoopRepository
import kotlin.math.max

/**
 * Post-sync self-heal for the edit-races-sync bug. Port of iOS PR #449
 * (Repository.restageFromRaw + Repository.selfHealEditedStages).
 *
 * THE BUG: when a user hand-corrects a night's wake (or bed) time via
 * [WhoopRepository.updateSleepSessionTimes], the stages are reshaped by [SleepWindowReclip] — which
 * FABRICATES a trailing "wake" block when no real per-second staging is available — and the row is
 * stamped `userEdited = true`. If the correction was made BEFORE the strap sync imported that night's
 * raw streams (or even after, but the reclip still only reshapes the stored summary), the post-sync
 * recompute PRESERVES the edit (correct) but NEVER re-derives the real stage breakdown from the
 * now-available raw sensor data — so the approximate/reclipped stages are frozen forever instead of
 * the real per-second staging WHOOP would show.
 *
 * THE FIX: a pass invoked from [IntelligenceEngine] (which runs after each sync backfill, before the
 * scoring loop) re-derives stages from the now-available raw over each edited night's LOCKED bounds
 * (effective onset → wake) and rewrites the stage breakdown ONLY — never the user's bed/wake
 * correction, never the `userEdited` flag. Lives in the analytics package (not the repository, as on
 * iOS) because [SleepStager.stageSession] is `internal` to `com.mova.analytics`; it takes the
 * [WhoopRepository] as a parameter, exactly as [IntelligenceEngine] already does.
 *
 * Idempotent + safe:
 *   - A night already staged from raw re-derives to byte-identical JSON ([AnalyticsEngine.encodeStages]
 *     is deterministic — sorted keys), so the equality check skips the write (steady state, no churn).
 *   - A night edited-too-early heals the moment its raw arrives and is dense.
 *   - A true imported night (raw never dense) is left untouched ([restageFromRaw] returns null).
 *   - Only ever touches `userEdited = 1` rows (the DAO query is scoped), and never moves the bounds.
 */
object SleepStageHealer {

    /**
     * Re-derive stages from the raw streams for `[start, end]` (read under the strap [deviceId]),
     * returning the encoded `stagesJSON`, or `null` when the strap does NOT densely cover the window —
     * i.e. there isn't enough worn-night data to stage (a couple of stray samples must not trigger a
     * degenerate [SleepStager.stageSession] that overwrites a good breakdown). ~1 sample / 2 min is
     * the floor (`max(20, windowSeconds / 120)`), matching iOS `Repository.restageFromRaw` exactly.
     *
     * The raw is read over a ±1h padded window (`[start - 3600, end + 3600]`) so the stager has lead-in
     * context, but the density gate counts ONLY samples strictly within `[start, end]` — padding must
     * not make a sparse in-window night look dense.
     */
    suspend fun restageFromRaw(
        repo: WhoopRepository,
        deviceId: String,
        start: Long,
        end: Long,
        // V2 staging (Settings → Advanced · Sleep staging). The analytics layer is
        // Context-free, so the flag is threaded in from the Context-aware caller. When true, stage with
        // SleepStagerV2; else V1. This PARAMETER defaults false so existing callers / tests are unaffected
        // — the stored preference the app threads in is default TRUE, so the shipped app gets V2. (V7 3b)
        useSleepStagerV2: Boolean = false,
        // Opt-in motion-aware wake refinement (#364 "Proposal 2" follow-up; density gate precedent #345).
        // Same Context-free threading as [useSleepStagerV2]; default false so existing callers/tests
        // are unaffected. Runs AFTER whichever stager above just ran and self-gates on the night's OWN
        // observed gravity + step density, so turning it on is a no-op for any night too sparse to trust
        // (e.g. a WHOOP 4.0, which never emits a step sample at all).
        useMotionAwareWake: Boolean = false,
    ): String? {
        val lo = start - 3_600L
        val hi = end + 3_600L
        val grav = repo.gravitySamplesForDevice(deviceId, lo, hi, IntelligenceEngine.STREAM_LIMIT)
        // Cheap density gate FIRST (count only) so a sparse imported night skips the three further reads.
        if (!isDense(grav, start, end)) return null
        val hr = repo.hrSamplesForDevice(deviceId, lo, hi, IntelligenceEngine.STREAM_LIMIT)
        val rr = repo.rrIntervalsForDevice(deviceId, lo, hi, IntelligenceEngine.STREAM_LIMIT)
        // Same provenance refusal as the nightly scan: an Oura ring's respiration rows are its own
        // per-window RATE stored as instrumentation, not the ~1 Hz raw ADC waveform this stager reads,
        // so they never reach a re-stage either. See `OuraRespScale.forScoring`. Mirrors Swift.
        val resp = OuraRespScale.forScoring(
            repo.respSamples(deviceId, lo, hi, IntelligenceEngine.STREAM_LIMIT), deviceId,
        )
        // Only read when the refinement might actually use it — no point paying for it on the (default) off path.
        val steps = if (useMotionAwareWake) repo.stepSamples(deviceId, lo, hi, IntelligenceEngine.STREAM_LIMIT) else emptyList()
        return restageFromSamples(start, end, grav, hr, rr, resp, useSleepStagerV2, steps, useMotionAwareWake)
    }

    /**
     * The density gate, in isolation: is the gravity stream dense enough over `[start, end]` to stage?
     * ~1 sample / 2 min, floored at 20 (`max(20, windowSeconds / 120)`) — matches iOS exactly. Counts
     * ONLY samples strictly within `[start, end]` (inclusive), so the ±1h read padding can't make a
     * sparse in-window night look dense. Pure — extracted so the heal-path test can assert the gate
     * without a repository.
     */
    fun isDense(grav: List<GravitySample>, start: Long, end: Long): Boolean {
        val inWindowGravity = grav.count { it.ts in start..end }
        val windowSeconds = max(1L, end - start)
        return inWindowGravity >= max(20L, windowSeconds / 120L)
    }

    /**
     * Pure re-stage: gate on gravity density, then run [SleepStager.stageSession] over the LOCKED
     * `[start, end]` bounds and encode deterministically via [AnalyticsEngine.encodeStages]. Returns
     * `null` when the raw isn't dense (caller keeps the stored stages). No I/O — the test feeds raw
     * sample lists directly. The `grav` list is the SAME ±1h-padded read [restageFromRaw] fetched;
     * [SleepStager.stageSession] clips each stream to `[start, end]` itself (`rowsBetween`), so passing
     * the padded lists is correct and matches the in-engine staging.
     */
    fun restageFromSamples(
        start: Long,
        end: Long,
        grav: List<GravitySample>,
        hr: List<HrSample>,
        rr: List<RrInterval>,
        resp: List<RespSample>,
        // Opt-in V2 staging: V2 cardiorespiratory recipe when true, else default V1 (default false
        // so existing callers / tests stay on V1 — the V1 path is byte-identical). (V7 Pillar 3b)
        useSleepStagerV2: Boolean = false,
        // Step stream for the motion-aware wake refinement below. Default empty keeps every existing
        // positional caller/test byte-identical (the refinement is a no-op with no steps either way).
        steps: List<StepSample> = emptyList(),
        // Opt-in motion-aware wake refinement (#364 follow-up): a post-pass over whichever stager above
        // just ran, reclassifying a hot-but-still wake segment to light. Default false, self-gated on
        // observed density either way — see [WakeMotionRefinement].
        useMotionAwareWake: Boolean = false,
    ): String? {
        if (!isDense(grav, start, end)) return null
        val segs = if (useSleepStagerV2) {
            SleepStagerV2.stageSession(start = start, end = end, grav = grav, hr = hr, rr = rr, resp = resp)
        } else {
            SleepStager.stageSession(start = start, end = end, grav = grav, hr = hr, rr = rr, resp = resp)
        }
        val refined = WakeMotionRefinement.apply(segs, grav, steps, useMotionAwareWake)
        return AnalyticsEngine.encodeStages(refined)
    }

    /**
     * 036/FR-10: per-process fall-back for the raw-input witness when the caller wires no persisted
     * accessors — still stops the per-PASS re-read this gate exists to kill; a relaunch just pays one
     * attempt per edited night before the witness banks. Keyed `healRawFp.v1.<computedId>.<startTs>`,
     * the same key the Swift twin writes into UserDefaults.
     */
    private val rawWitnessByNight = HashMap<String, String>()

    /**
     * The per-night raw-input witness for the FR-10 gate, as one string: the ±1 h padded bounds, the
     * per-window stream fingerprint (every scored raw stream's count + frontier), the per-window HR
     * fingerprint, and the stager toggles. Every input that can change the re-derived stages is in the
     * string, so a matching witness can only re-derive the same JSON — and any insert, re-edit, or
     * toggle flip moves it. Pure; extracted so the JVM test pins the literal the production loop builds.
     */
    internal fun healWitness(
        lo: Long, hi: Long, streamFp: String, hrCount: Int, hrMaxTs: Long,
        useV2: Boolean, useMotionAware: Boolean,
    ): String = "$lo-$hi|$streamFp|hr$hrCount:$hrMaxTs|v2:$useV2|mw:$useMotionAware"

    /**
     * Self-heal pass: re-derive stages from the now-available raw for every user-edited night in
     * `[windowStart, windowEnd]` under the COMPUTED source ([computedDeviceId]), and rewrite the stage
     * breakdown ONLY (via [WhoopRepository.updateSleepStages], scoped to `userEdited = 1`), never the
     * user's bed/wake correction. Reads/writes the COMPUTED source — the SAME one [IntelligenceEngine]
     * reads its edited rows from — so the healed stages flow straight into the daily aggregate this run.
     *
     * Idempotent: a night already staged from raw re-derives to the same JSON (equality-skip, no
     * write); a night edited-too-early heals the moment its raw arrives; a true imported night (raw
     * never dense) is left untouched ([restageFromRaw] returns null). Returns the (possibly refreshed)
     * edited rows so the caller scores the corrected breakdown — mirrors iOS
     * `Repository.selfHealEditedStages`.
     */
    suspend fun selfHealEditedStages(
        repo: WhoopRepository,
        computedDeviceId: String,
        strapDeviceId: String,
        windowStart: Long,
        windowEnd: Long,
        // V2 staging, threaded from IntelligenceEngine (read off SharedPreferences by the
        // Context-aware caller). This PARAMETER defaults false so callers/tests that don't pass it are
        // unaffected; the stored preference is default TRUE, so the shipped app gets V2. (3b)
        useSleepStagerV2: Boolean = false,
        // Opt-in motion-aware wake refinement (#364 follow-up), threaded the same way. Default false.
        useMotionAwareWake: Boolean = false,
        // 036/FR-10: persisted per-night raw-input witness accessors (AppViewModel wires them to
        // SharedPreferences, mirroring stepsMotionCacheGet/Set). Null keeps callers/tests on the
        // in-memory map above. The witness is two index-only aggregates (`dayStreamFingerprint` +
        // `dayHrFingerprint`, no rows materialized) plus the bounds and stager toggles: when it matches
        // the last attempt's, the same raw can only re-derive the same stages, so the ~54 h stream
        // re-read is skipped; any insert (offload, hosted pull, import) or toggle flip moves it and the
        // night is read again. Recorded only AFTER the attempt resolves — a failed write retries.
        healWitnessGet: ((String) -> String?)? = null,
        healWitnessSet: ((String, String) -> Unit)? = null,
    ): List<SleepSession> {
        suspend fun editedRows(): List<SleepSession> =
            repo.sleepSessionsForDevice(computedDeviceId, windowStart, windowEnd).filter { it.userEdited }
        fun recordWitness(key: String, witness: String) {
            rawWitnessByNight[key] = witness
            healWitnessSet?.invoke(key, witness)
        }

        val edited = editedRows()
        if (edited.isEmpty()) return emptyList()
        var healed = false
        for (row in edited) {
            // Re-derive over the LOCKED corrected window (effective onset → wake), reading raw under the
            // STRAP id (where the sensor streams live), not the computed namespace. Skip when the raw
            // isn't dense yet, or when the result already matches what's stored (steady state — no write).
            val lo = row.effectiveStartTs - 3_600L
            val hi = row.endTs + 3_600L
            val fpKey = "healRawFp.v1.$computedDeviceId.${row.startTs}"
            val streams = repo.dayStreamFingerprint(strapDeviceId, lo, hi)
            val (hrCount, hrMax) = repo.dayHrFingerprint(strapDeviceId, lo, hi)
            val witness = healWitness(lo, hi, streams, hrCount, hrMax,
                useSleepStagerV2, useMotionAwareWake)
            if ((healWitnessGet?.invoke(fpKey) ?: rawWitnessByNight[fpKey]) == witness) continue
            val newJSON = restageFromRaw(repo, strapDeviceId, row.effectiveStartTs, row.endTs,
                useSleepStagerV2, useMotionAwareWake)
            if (newJSON == null || newJSON == row.stagesJSON) {
                recordWitness(fpKey, witness)
                continue
            }
            // Keyed by the IMMUTABLE detected startTs (never effectiveStartTs) so it lands on the right
            // primary-key row; the DAO scopes the write to userEdited = 1.
            val n = repo.updateSleepStages(computedDeviceId, row.startTs, newJSON)
            if (n > 0) {
                healed = true
                recordWitness(fpKey, witness)
            }
        }
        return if (healed) editedRows() else edited
    }
}
