package com.mova.analytics

import com.mova.data.StepSample

/**
 * Wrap-aware step derivation from the strap's cumulative `step_motion_counter@57`, shared by the daily
 * total ([AnalyticsEngine.analyzeDay]) and any windowed total (a manual workout's `[start, end]`, #398).
 *
 * `step_motion_counter@57` is a CUMULATIVE u16 motion counter: it climbs for both locomotion and some
 * non-step wrist motion, and wraps at 65536. On classed WHOOP 5/MG records, the increment ending at each
 * sample is counted only when the strap labels that sample walk (1) or run (2); still (0) and unknown are
 * rejected. A wholly unclassed legacy window retains the old counter-only estimate so pre-migration history
 * remains readable. The caller applies its per-user `stepTicksPerStep` calibration afterwards. The result is
 * still an estimate, not cloud/clinical parity.
 *
 * Byte-for-byte twin of the Swift `StepsCounter.stepsInWindow`.
 */
object StepsCounter {
    private val LOCOMOTION_ACTIVITY_CLASSES = setOf(1, 2)

    internal fun hasActivityClasses(samples: List<StepSample>): Boolean =
        samples.any { it.activityClass != null }

    internal fun shouldCountDelta(activityClass: Int?, hasActivityClasses: Boolean): Boolean =
        !hasActivityClasses || activityClass in LOCOMOTION_ACTIVITY_CLASSES

    /** Absolute reboot/wrap guard retained independently from the rate plausibility gate below. */
    const val MAX_STEP_DELTA = 512

    /** Four ticks/second is already 240 steps/minute. A larger one-second increment is wrist motion,
     * corruption or delayed counter publication, not plausible gait. The allowance scales with the real
     * timestamp gap so seven ticks across two seconds survive a missing 1 Hz record. */
    const val MAX_TICKS_PER_SECOND = 4

    internal fun isPlausibleDelta(previousTs: Long, currentTs: Long, delta: Int): Boolean {
        if (delta !in 1 until MAX_STEP_DELTA) return false
        val elapsed = currentTs - previousTs
        if (elapsed <= 0L) return false
        val rateAllowance = if (elapsed >= MAX_STEP_DELTA / MAX_TICKS_PER_SECOND) {
            MAX_STEP_DELTA - 1L
        } else {
            elapsed * MAX_TICKS_PER_SECOND
        }
        return delta.toLong() <= rateAllowance
    }

    /**
     * Raw wrap-aware locomotion-tick total across [samples]. When any sample carries [StepSample.activityClass],
     * each positive increment is attributed to the later sample and retained only for walk/run. When the
     * whole window is legacy-unclassed, all valid increments retain the historical counter-only fallback.
     * Sorts by `ts` internally and returns `null` for fewer than two samples or no retained movement.
     */
    fun stepsInWindow(samples: List<StepSample>): Int? {
        val sorted = samples.sortedBy { it.ts }
        if (sorted.size < 2) return null
        val hasActivityClasses = hasActivityClasses(sorted)
        var total = 0
        for (i in 1 until sorted.size) {
            val delta = (sorted[i].counter - sorted[i - 1].counter) and 0xFFFF // wrap-aware u16 increment
            val isLocomotion = shouldCountDelta(sorted[i].activityClass, hasActivityClasses)
            if (isLocomotion && isPlausibleDelta(sorted[i - 1].ts, sorted[i].ts, delta)) total += delta
        }
        return if (total > 0) total else null
    }

    /** One calibration day for the @57 divisor fit: the strap's raw locomotion-tick total (the
     *  [stepsInWindow] output BEFORE `stepTicksPerStep` divides it) and the phone's measured step
     *  count for the SAME day. */
    data class TickCalibrationPoint(val ticks: Double, val steps: Double)

    /** The fitted personal divisor and how many usable overlap days fed it. */
    data class TickScaleFit(
        /** Counter ticks per real step — the value `stepTicksPerStep` should carry. */
        val coefficient: Double,
        /** How many usable overlap days entered the fit. */
        val sampleDays: Int,
    )

    /** A day must bank at least this many locomotion ticks AND this many phone steps for its ratio
     *  to enter the fit — a strap worn for an hour or a phone left at home yields a coverage
     *  artifact, not a gait constant. The same floor applies to both sides. */
    const val MIN_TICKS_FOR_FIT = 200.0
    const val MIN_STEPS_FOR_FIT = 200.0

    /** The fit may only land inside the same range the manual stepper accepts (ProfileStore clamps
     *  0.5–30 — a 5/MG counter overcount can reach ~24×), so a degenerate window can never write a
     *  divisor the UI itself would reject. */
    const val MIN_FITTED_TICKS_PER_STEP = 0.5
    const val MAX_FITTED_TICKS_PER_STEP = 30.0

    /** Whether a day's pair is usable for the fit: both halves banked past their floors.
     *  Byte-for-byte twin of Swift `StepsCounter.isUsableTickPoint`. */
    internal fun isUsableTickPoint(point: TickCalibrationPoint): Boolean =
        point.ticks >= MIN_TICKS_FOR_FIT && point.steps >= MIN_STEPS_FOR_FIT

    /** How many of [points] have BOTH halves banked well enough to pin a ratio — the fit's input
     *  count, surfaced so the UI can report progress toward
     *  [StepsEstimateEngine.MIN_CALIBRATION_DAYS] even when no fit exists yet.
     *  Byte-for-byte twin of Swift `StepsCounter.usableTickCalibrationDays`. */
    fun usableTickCalibrationDays(points: List<TickCalibrationPoint>): Int =
        points.count(::isUsableTickPoint)

    /**
     * Fit the personal ticks-per-step divisor from days carrying BOTH a strap tick total and a
     * phone step count. Robust like [StepsEstimateEngine.calibrate]: a weighted median of per-day
     * ticks/steps ratios, so one odd day can't drag the divisor. Each day votes with weight
     * min(ticks, steps) — the SMALLER side bounds how much overlap the pair actually covers, so a
     * half-worn-strap day (low ticks) or a phone-left-home day (low steps) pins the ratio weakly
     * instead of poisoning it. Returns null under [StepsEstimateEngine.MIN_CALIBRATION_DAYS]
     * usable days — the caller keeps the divisor already in force. Byte-for-byte twin of Swift
     * `StepsCounter.fitTicksPerStep`.
     */
    fun fitTicksPerStep(points: List<TickCalibrationPoint>): TickScaleFit? {
        val usable = points.filter(::isUsableTickPoint)
        if (usable.size < StepsEstimateEngine.MIN_CALIBRATION_DAYS) return null
        val ratios = usable.map { it.ticks / it.steps }
        val weights = usable.map { minOf(it.ticks, it.steps) }
        val k = StepsEstimateEngine.weightedMedian(ratios, weights)
        if (k <= 0) return null
        return TickScaleFit(k.coerceIn(MIN_FITTED_TICKS_PER_STEP, MAX_FITTED_TICKS_PER_STEP), usable.size)
    }
}
