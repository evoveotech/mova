package com.mova.data

import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.TemporalAdjusters

internal data class GoalWeek(val monday: LocalDate, val zone: ZoneId) {
    val start: Instant get() = monday.atStartOfDay(zone).toInstant()
    val end: Instant get() = monday.plusWeeks(1).atStartOfDay(zone).toInstant()
}

internal fun weekAt(now: Instant, zone: ZoneId): GoalWeek = GoalWeek(
    now.atZone(zone).toLocalDate().with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY)),
    zone,
)

internal enum class GoalResult { Open, Partial, NoRecords, Met, Missed }

internal data class GoalProgress(
    val minimum: Int,
    val observed: Int,
    val result: GoalResult,
    val partial: Boolean,
    val tracked: Boolean,
    val open: Boolean,
)

/** Takes the retained Workout history rows after source filtering and duplicate selection. */
internal fun TrackedWorkoutGoal.progress(
    week: GoalWeek,
    now: Instant,
    workouts: List<WorkoutRow>,
): GoalProgress {
    val start = week.start.toEpochMilli()
    val end = week.end.toEpochMilli()
    val cutoff = now.toEpochMilli()
    val open = cutoff < end
    val through = minOf(end, cutoff)
    val minimum = targets.filter { it.effectiveAt <= start }.maxBy { it.effectiveAt }.minimum
    val partial = intervals.none { it.startedAt <= start && (it.endedAt ?: Long.MAX_VALUE) >= through }
    val tracked = intervals.any { it.startedAt <= through && (it.endedAt ?: Long.MAX_VALUE) > start }
    val observed = workouts.count { workout ->
        val began = workout.startTs * 1000
        began >= start && began < end && workout.endTs > workout.startTs &&
            workout.endTs <= now.epochSecond && intervals.any { interval ->
                began >= interval.startedAt && began < (interval.endedAt ?: Long.MAX_VALUE)
            }
    }
    val result = when {
        observed == 0 -> GoalResult.NoRecords
        open -> GoalResult.Open
        observed >= minimum -> GoalResult.Met
        partial -> GoalResult.Partial
        else -> GoalResult.Missed
    }
    return GoalProgress(minimum, observed, result, partial, tracked, open)
}

/** Why a workout did not count — the first eligibility check it failed, in the same predicate
 * order [progress] applies them: in-week, complete, not-finished-in-the-future, inside a tracking
 * interval. Swift twin: `StrandAnalytics/GoalExclusion` (spec 027). */
internal enum class GoalExclusion { OutsideWeek, ZeroDuration, UnfinishedOrFuture, OutsideTracking }

internal data class GoalWorkoutPartition(
    val counted: List<WorkoutRow>,
    val excluded: List<Pair<WorkoutRow, GoalExclusion>>,
)

/** Splits the retained history into the workouts that counted for [week] and the ones that did
 * not (with the reason), so the UI can disclose WHICH rows made the number instead of only naming
 * it. `partition(…).counted.size` always equals `progress(…).observed` — pinned by test on both
 * platforms; the Swift twin is `Goals.goalWorkoutPartition` (spec 027). */
internal fun TrackedWorkoutGoal.partitionWorkouts(
    week: GoalWeek,
    now: Instant,
    workouts: List<WorkoutRow>,
): GoalWorkoutPartition {
    val start = week.start.toEpochMilli()
    val end = week.end.toEpochMilli()
    val nowSec = now.epochSecond
    val counted = mutableListOf<WorkoutRow>()
    val excluded = mutableListOf<Pair<WorkoutRow, GoalExclusion>>()
    for (workout in workouts) {
        val began = workout.startTs * 1000
        val reason = when {
            began < start || began >= end -> GoalExclusion.OutsideWeek
            workout.endTs <= workout.startTs -> GoalExclusion.ZeroDuration
            workout.endTs > nowSec -> GoalExclusion.UnfinishedOrFuture
            intervals.none { began >= it.startedAt && began < (it.endedAt ?: Long.MAX_VALUE) } ->
                GoalExclusion.OutsideTracking
            else -> null
        }
        if (reason == null) counted.add(workout) else excluded.add(workout to reason)
    }
    return GoalWorkoutPartition(counted, excluded)
}
