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
