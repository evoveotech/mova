package com.mova.analytics

/**
 * The numbers a weight screen shows, derived once so every surface agrees.
 *
 * Swift twin: `Packages/StrandAnalytics/…/WeightTrendSummary.swift`.
 *
 * Pure, DB-free, clock-injected. It composes `GoalMeasure.WEIGHT_TREND` (the 10-day-half-life
 * EWMA) and `GoalMilestones.observedRatePerDay` (its least-squares rate fit) — a second
 * smoothing here would give the app two different answers to "what do I weigh?".
 *
 * Every derived figure is read off the SMOOTHED series, never off raw scale readings; the latest
 * RAW reading is still reported, labelled separately. Dates are epoch-SECOND `Double`s.
 */

/** What a weight screen needs to render: the last reading, the smoothed trend, and how that
 *  trend has moved. Any figure that cannot be honestly derived is `null`, never zero.
 *  Swift twin: `WeightTrendSummary` struct. */
data class WeightTrendSummary(
    /** The most recent plausible reading, exactly as measured. */
    val latestKg: Double,
    /** When that reading was taken (epoch seconds). */
    val latestAt: Double,
    /** The smoothed centre — the number a goal, a rate or a comparison should be computed from. */
    val trendKg: Double,
    /** False while the EWMA is still cold-starting (fewer than `GoalMeasure.TREND_RELIABLE_AFTER`
     *  readings). Show the number, but do not turn it into a verdict yet. */
    val isTrendReliable: Boolean,
    /** Change in the TREND over the last 7 days. Null when no reading is old enough. */
    val change7dKg: Double?,
    /** Change in the TREND over the last 30 days. Null when nothing that old exists. */
    val change30dKg: Double?,
    /** Least-squares rate through the smoothed series, kg per week. Null until the fit has enough
     *  span and enough points to mean anything. */
    val ratePerWeekKg: Double?,
    /** How many readings the summary rests on. */
    val readingCount: Int,
) {

    companion object {

        /** The smoothed series itself, dated — for a caller that wants to DRAW the trend rather
         *  than read its endpoint. Same filter and same fold as [summarize].
         *  Swift twin: `WeightTrendSummary.smoothedSeries`. */
        fun smoothedSeries(samples: List<GoalMeasure.DatedSample>): List<GoalMeasure.DatedSample> {
            val usable = samples
                .filter { GoalMeasure.isPlausible(it.value, GoalMeasure.WEIGHT_TREND) }
                .sortedBy { it.date }
            val centres = GoalMeasure.smoothedSeriesDated(usable, GoalMeasure.WEIGHT_TREND)
            return usable.map { it.date }.zip(centres).map { (date, centre) ->
                GoalMeasure.DatedSample(date, centre)
            }
        }

        /** Derive the summary from dated weigh-ins, in any order. Returns null when nothing
         *  plausible remains — an empty scale history has no summary, and a fabricated one would
         *  be worse.
         *
         *  Implausible readings are dropped with the SAME rule the fold applies, because
         *  `smoothedSeries` returns one centre per kept value: filtering here and not there would
         *  shift every centre onto the wrong date.
         *  Swift twin: `WeightTrendSummary.summarize`. */
        fun summarize(
            samples: List<GoalMeasure.DatedSample>,
            now: Double,
        ): WeightTrendSummary? {
            val usable = samples
                .filter { GoalMeasure.isPlausible(it.value, GoalMeasure.WEIGHT_TREND) }
                .sortedBy { it.date }
            val newest = usable.lastOrNull() ?: return null

            val centres = GoalMeasure.smoothedSeriesDated(usable, GoalMeasure.WEIGHT_TREND)
            val trend = centres.lastOrNull() ?: return null
            val dated = usable.map { it.date }.zip(centres)

            /** The smoothed centre as it stood at or before [days] ago — the honest "what did the
             *  trend read back then?". Null when the history does not reach that far.
             *  Swift twin: `WeightTrendSummary.centre(daysAgo:)`. */
            fun centre(daysAgo: Int): Double? {
                val cutoff = now - daysAgo * 86_400.0
                return dated.lastOrNull { it.first <= cutoff }?.second
            }

            val rate = GoalMilestones.observedRatePerDay(
                series = dated.map { GoalMilestones.Sample(date = it.first, value = it.second) },
                now = now,
            )

            return WeightTrendSummary(
                latestKg = newest.value,
                latestAt = newest.date,
                trendKg = trend,
                isTrendReliable = centres.size >= GoalMeasure.TREND_RELIABLE_AFTER,
                change7dKg = centre(7)?.let { trend - it },
                change30dKg = centre(30)?.let { trend - it },
                ratePerWeekKg = rate?.let { it * 7.0 },
                readingCount = usable.size,
            )
        }
    }
}
