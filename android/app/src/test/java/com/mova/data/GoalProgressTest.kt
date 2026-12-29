package com.mova.data

import com.mova.ui.WorkoutEditing
import org.junit.Assert.*
import org.junit.Test
import java.time.Duration
import java.time.Instant
import java.time.ZoneId

class GoalProgressTest {
    private val zone = ZoneId.of("Europe/Berlin")
    private val week = weekAt(Instant.parse("2026-03-26T14:00:00Z"), zone)
    private val start = week.start
    private val end = week.end

    @Test
    fun localWeekUsesCalendarMidnightAcrossDaylightSaving() {
        assertEquals(Instant.parse("2026-03-22T23:00:00Z"), start)
        assertEquals(Instant.parse("2026-03-29T22:00:00Z"), end)
        assertEquals(167L, Duration.between(start, end).toHours())
        assertEquals(week, weekAt(end.minusSeconds(1), zone))
        assertEquals(end, weekAt(end, zone).start)
    }

    @Test
    fun countedByStartAfterHistoryDeduplicationAndOnlyWhenComplete() {
        val history = WorkoutEditing.dedupCrossSource(listOf(
            workout(start, "my-whoop"),
            workout(start.plusSeconds(5), "health-connect"),
            workout(start.plusSeconds(3600), "lifting-import"),
            workout(start.minusSeconds(3600), "apple-health"),
            workout(end.minusSeconds(5), "activity-file"),
            workout(end, "health-connect").copy(sport = "Tennis"),
            workout(start.plusSeconds(7200), "activity-file").let { it.copy(endTs = it.startTs) },
        ))
        val tracked = goal()
        val atClose = tracked.progress(week, end, history)
        assertEquals(2, atClose.observed)
        assertEquals(GoalResult.Missed, atClose.result)
        val afterCompletion = tracked.progress(week, end.plusSeconds(3600), history)
        assertEquals(3, afterCompletion.observed)
        assertEquals(GoalResult.Met, afterCompletion.result)
    }

    @Test
    fun emptyPeriodsAndPartialTrackingDoNotBecomeMisses() {
        val tracked = goal()
        assertEquals(GoalResult.NoRecords, tracked.progress(week, end, emptyList()).result)
        val recorded = listOf(workout(start.plusSeconds(7200), "activity-file"))
        assertEquals(GoalResult.Open, tracked.progress(week, start.plusSeconds(10_800), recorded).result)
        val partial = tracked.copy(intervals = listOf(
            interval(start, start.plusSeconds(3600)),
            interval(start.plusSeconds(10_800), null),
        ))
        val eligible = recorded + workout(start.plusSeconds(14_400), "activity-file")
        val closed = partial.progress(week, end, eligible)
        assertEquals(1, closed.observed)
        assertTrue(closed.partial)
        assertEquals(GoalResult.Partial, closed.result)
        assertEquals(
            GoalResult.Met,
            partial.copy(targets = listOf(WorkoutGoalTarget(1, start.toEpochMilli(), 1)))
                .progress(week, end, eligible).result,
        )
    }

    @Test
    fun partitionAgreesWithObservedAndNamesReasons() {
        val history = WorkoutEditing.dedupCrossSource(listOf(
            workout(start, "my-whoop"),
            workout(start.plusSeconds(3600), "lifting-import"),
            workout(start.minusSeconds(3600), "apple-health"),
            workout(end.minusSeconds(5), "activity-file"),
            workout(end, "health-connect").copy(sport = "Tennis"),
            workout(start.plusSeconds(7200), "activity-file").let { it.copy(endTs = it.startTs) },
        ))
        val tracked = goal()
        val atClose = tracked.partitionWorkouts(week, end, history)
        assertEquals(tracked.progress(week, end, history).observed, atClose.counted.size)
        assertEquals(4, atClose.excluded.size)
        assertEquals(2, atClose.excluded.count { it.second == GoalExclusion.OutsideWeek })
        assertEquals(1, atClose.excluded.count { it.second == GoalExclusion.ZeroDuration })
        assertEquals(1, atClose.excluded.count { it.second == GoalExclusion.UnfinishedOrFuture })

        val paused = tracked.copy(intervals = listOf(
            interval(start, start.plusSeconds(3600)),
            interval(start.plusSeconds(10_800), null),
        ))
        val eligible = listOf(
            workout(start.plusSeconds(7200), "activity-file"),
            workout(start.plusSeconds(14_400), "activity-file"),
        )
        val duringPause = paused.partitionWorkouts(week, end, eligible)
        assertEquals(paused.progress(week, end, eligible).observed, duringPause.counted.size)
        assertEquals(listOf(GoalExclusion.OutsideTracking), duringPause.excluded.map { it.second })
    }

    @Test
    fun nextWeekTargetDoesNotRewriteHistory() {
        val tracked = goal().copy(targets = goal().targets + WorkoutGoalTarget(1, end.toEpochMilli(), 5))
        assertEquals(3, tracked.progress(week, end, emptyList()).minimum)
        assertEquals(5, tracked.progress(weekAt(end, zone), end.plusSeconds(1), emptyList()).minimum)
    }

    private fun goal() = TrackedWorkoutGoal(
        WorkoutGoal(1, start.toEpochMilli(), zone.id),
        listOf(WorkoutGoalTarget(1, start.toEpochMilli(), 3)),
        listOf(interval(start, null)),
    )

    private fun interval(started: Instant, ended: Instant?) =
        WorkoutGoalInterval(1, started.toEpochMilli(), ended?.toEpochMilli())

    private fun workout(started: Instant, device: String) = WorkoutRow(
        deviceId = device,
        startTs = started.epochSecond,
        endTs = started.epochSecond + 1800,
        sport = "Running",
        source = if (device == "my-whoop") "whoop" else "imported",
        avgHr = 140.takeIf { device == "my-whoop" },
    )
}
