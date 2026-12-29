package com.mova.analytics

import kotlin.math.max
import kotlin.math.pow

/**
 * The measurement rules behind goal tracking: how a goal's "where am I now" number is derived.
 *
 * PARTIAL PORT (spec 031): only the members the weight series composes — the plausibility
 * bounds, the dated/undated EWMA folds, and the reliability floor. The fork's full file also
 * carries the run/consistency/sleep/score windows, the weekly-execution rule and the plain
 * aggregates; those land with the goal-tracking spec that needs them.
 *
 * Swift twin: `Packages/StrandAnalytics/…/GoalMeasure.swift`.
 *
 * Nothing here reads a store or a clock: callers pass the values they already hold, pre-filtered
 * to the window they want (the window LENGTHS are defined here so both sides agree on them).
 * Dated samples carry epoch-SECOND `Double`s — the exact domain Swift's `Date` folds over.
 */
object GoalMeasure {

    /** Weigh-ins older than this don't describe "now". Longer than the other windows because
     *  weighing in is sporadic for most people: a month of silence is normal, half a year is not.
     *  Swift twin: `GoalMeasure.weightWindowDays`. */
    const val WEIGHT_WINDOW_DAYS = 90

    /** Settings for a smoothed goal trend.
     *  Swift twin: `GoalMeasure.TrendCfg`. */
    data class TrendCfg(
        /** Hard plausibility bounds. These reject garbage (a 0 kg sample, a pounds value mistaken
         *  for kg) — they are NOT there to police the metric itself. */
        val minVal: Double,
        val maxVal: Double,
        /** Days for the centre to move half-way to a new, sustained level. */
        val halfLifeDays: Double,
    )

    /** Body-weight trend config. A 10-day half-life is the usual trend-weight setting: it follows
     *  a real change within a couple of weeks while ignoring the 1-2 kg of daily water/food swing
     *  that makes a raw scale reading useless for judging a goal.
     *  Swift twin: `GoalMeasure.weightTrend`. */
    val WEIGHT_TREND = TrendCfg(minVal = 25.0, maxVal = 400.0, halfLifeDays = 10.0)

    /** A goal measurement plus whether it rests on enough data to judge.
     *  Swift twin: `GoalMeasure.Smoothed`. */
    data class Smoothed(
        /** The smoothed centre — the value a goal's progress and trend should be computed from. */
        val value: Double,
        /** False while the baseline is still cold-starting. */
        val isReliable: Boolean,
    )

    /** Nights before a trend is considered settled enough to judge a goal on.
     *  Swift twin: `GoalMeasure.trendReliableAfter`. */
    const val TREND_RELIABLE_AFTER = 4

    /** Smoothed centre of a measurement series, oldest → newest.
     *
     *  A plain half-life EWMA over plausibility-bounded values, NOT `Baselines.foldHistory`:
     *  bounds reject only impossible values, and everything plausible is folded — for body weight
     *  a real step change must be followed, not gated out as an artefact.
     *  Swift twin: `GoalMeasure.smoothedTrend(_:cfg:)`. */
    fun smoothedTrend(values: List<Double>, cfg: TrendCfg): Smoothed? {
        val centres = smoothedSeries(values, cfg)
        val last = centres.lastOrNull() ?: return null
        return Smoothed(value = last, isReliable = centres.size >= TREND_RELIABLE_AFTER)
    }

    /** The same fold as [smoothedTrend], keeping EVERY intermediate centre rather than only the
     *  final one — oldest → newest, one entry per plausible input.
     *  Swift twin: `GoalMeasure.smoothedSeries(_:cfg:)`. */
    fun smoothedSeries(values: List<Double>, cfg: TrendCfg): List<Double> {
        val usable = values.filter { isPlausible(it, cfg) }
        val first = usable.firstOrNull() ?: return emptyList()
        val lambda = 1.0 - 0.5.pow(1.0 / max(cfg.halfLifeDays, 0.5))
        var centre = first
        val centres = mutableListOf(first)
        for (value in usable.drop(1)) {
            centre = lambda * value + (1.0 - lambda) * centre
            centres.add(centre)
        }
        return centres
    }

    /** Whether a raw reading is inside [cfg]'s plausibility bounds — i.e. whether the fold will
     *  keep it. Public because a caller pairing values with DATES has to drop the same readings
     *  this does, or the two lists stop lining up.
     *  Swift twin: `GoalMeasure.isPlausible`. */
    fun isPlausible(value: Double, cfg: TrendCfg): Boolean =
        value >= cfg.minVal && value <= cfg.maxVal && value.isFinite()

    /** One dated reading: [date] is epoch SECONDS. */
    data class DatedSample(val date: Double, val value: Double)

    /** The fold for DATED readings, oldest → newest: the half-life counts days, not readings.
     *
     *  Each step decays by the days since the previous reading, so a gap of weeks lets the old
     *  level go and a single reading still moves the centre only a little. Readings closer than a
     *  day apart count as a day, so a second weigh-in on the same day is not dropped.
     *  Swift twin: `GoalMeasure.smoothedSeries(dated:cfg:)`. */
    fun smoothedSeriesDated(samples: List<DatedSample>, cfg: TrendCfg): List<Double> {
        val usable = samples.filter { isPlausible(it.value, cfg) }.sortedBy { it.date }
        val first = usable.firstOrNull() ?: return emptyList()
        val halfLife = max(cfg.halfLifeDays, 0.5)
        var centre = first.value
        var previous = first.date
        val centres = mutableListOf(centre)
        for (sample in usable.drop(1)) {
            val days = max(1.0, (sample.date - previous) / 86_400)
            val lambda = 1.0 - 0.5.pow(days / halfLife)
            centre = lambda * sample.value + (1.0 - lambda) * centre
            centres.add(centre)
            previous = sample.date
        }
        return centres
    }

    /** [smoothedTrend] for dated readings, with the day-based fold.
     *  Swift twin: `GoalMeasure.smoothedTrend(dated:cfg:)`. */
    fun smoothedTrendDated(samples: List<DatedSample>, cfg: TrendCfg): Smoothed? {
        val centres = smoothedSeriesDated(samples, cfg)
        val last = centres.lastOrNull() ?: return null
        return Smoothed(value = last, isReliable = centres.size >= TREND_RELIABLE_AFTER)
    }
}
