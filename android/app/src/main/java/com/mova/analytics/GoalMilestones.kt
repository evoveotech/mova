package com.mova.analytics

import kotlin.math.min

/**
 * Where a goal stands against its plan: the fitted-rate math `WeightTrendSummary` composes.
 *
 * PARTIAL PORT (spec 031): only the rate fit — `Course`/`Verdict`/`course(...)` (planned-vs-
 * observed verdicts, projection horizon) is goal-surface work that lands with its own spec.
 *
 * Swift twin: `Packages/StrandAnalytics/…/GoalMilestones.swift`.
 */
object GoalMilestones {

    /** Days of history the rate fit needs before it says anything.
     *  Swift twin: `GoalMilestones.minimumRateDays`. */
    const val MINIMUM_RATE_DAYS = 14

    /** Distinct measurements the rate fit needs. Two points through noise is a line, not a trend.
     *  Swift twin: `GoalMilestones.minimumRatePoints`. */
    const val MINIMUM_RATE_POINTS = 8

    /** Window the observed rate is fitted over.
     *  Swift twin: `GoalMilestones.rateWindowDays`. */
    const val RATE_WINDOW_DAYS = 28

    /** One dated measurement. Callers pass the SMOOTHED series where one exists (`GoalMeasure`),
     *  so a day of water weight cannot tilt the fitted rate. [date] is epoch SECONDS.
     *  Swift twin: `GoalMilestones.Sample`. */
    data class Sample(val date: Double, val value: Double)

    /** Least-squares slope in units per day over the recent window. Null when the window is too
     *  short or too sparse to fit a line worth trusting.
     *  [minimumPoints] lets a sparse series (runs, body measurements) fit with fewer readings than
     *  the daily weight series the default is set for.
     *  [now] and `Sample.date` are epoch SECONDS.
     *  Swift twin: `GoalMilestones.observedRatePerDay`. */
    fun observedRatePerDay(
        series: List<Sample>,
        now: Double,
        windowDays: Int = RATE_WINDOW_DAYS,
        minimumPoints: Int = MINIMUM_RATE_POINTS,
    ): Double? {
        val cutoff = now - windowDays * 86_400.0
        val window = series.filter { it.date >= cutoff && it.date <= now && it.value.isFinite() }
            .sortedBy { it.date }
        if (window.size < minimumPoints) return null
        val first = window.first()
        val last = window.last()
        val spanDays = (last.date - first.date) / 86_400
        // A window of N days holds readings on N days, which span N - 1 days. Demanding the full
        // MINIMUM_RATE_DAYS from the 14-day window asked for more than it can hold, so it never fit.
        val requiredSpanDays = min(MINIMUM_RATE_DAYS.toDouble(), (windowDays - 1).toDouble())
        if (spanDays < requiredSpanDays) return null

        val xs = window.map { (it.date - first.date) / 86_400 }
        val ys = window.map { it.value }
        val n = window.size.toDouble()
        val meanX = xs.sum() / n
        val meanY = ys.sum() / n
        var numerator = 0.0
        var denominator = 0.0
        for (i in xs.indices) {
            numerator += (xs[i] - meanX) * (ys[i] - meanY)
            denominator += (xs[i] - meanX) * (xs[i] - meanX)
        }
        if (denominator <= 1e-9) return null
        return numerator / denominator
    }
}
