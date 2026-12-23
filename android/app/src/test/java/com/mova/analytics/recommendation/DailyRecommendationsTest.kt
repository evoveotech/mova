package com.mova.analytics.recommendation

import com.mova.analytics.recommendation.DailyRecommendations.Night
import com.mova.analytics.recommendation.DailyRecommendations.Result
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset

class DailyRecommendationsTest {
    private val zone = ZoneOffset.UTC
    private val day = LocalDate.parse("2026-12-11")
    private val now = Instant.parse("2026-12-11T12:00:00Z")
    private val night = Night("whoop", day, now.minusSeconds(43_200), now.minusSeconds(14_400), 400.0, 480.0, 32.0, 72)
    private val baseline = (1L..14L).map { offset ->
        night.copy(
            wakeDay = day.minusDays(offset),
            startedAt = night.startedAt.minusSeconds(offset * 86_400),
            endedAt = night.endedAt.minusSeconds(offset * 86_400),
            hrv = 60.0 + offset % 3,
            restingHr = 50 + (offset % 3).toInt(),
        )
    }

    private fun evaluate(rows: List<Night>) = DailyRecommendations.evaluate(now, zone, day, rows)

    @Test
    fun sleepWinsOverEligibleActivityAndIsDeterministic() {
        val records = baseline + night
        assertEquals(Result.SleepOpportunity(night), evaluate(records))
        repeat(5) { assertEquals(evaluate(records), evaluate(records.reversed() + night)) }
    }

    @Test
    fun activityUsesSameSourcePersonalBaseline() {
        val current = night.copy(asleepMinutes = 480.0)
        val result = evaluate(baseline + current)
        assertTrue(result is Result.ActivityCheckIn)
        assertEquals(result, evaluate((baseline + current).reversed()))
        assertEquals(Result.Insufficient, evaluate(baseline.map { it.copy(sourceId = "other") } + current))
    }

    @Test
    fun missingStaleFutureAndConflictingCyclesAreUnavailable() {
        assertEquals(Result.Insufficient, evaluate(emptyList()))
        assertEquals(Result.Insufficient, evaluate(baseline))
        assertEquals(Result.Insufficient, evaluate(listOf(night.copy(endedAt = now.plusSeconds(1)))))
        assertEquals(Result.Insufficient, evaluate(listOf(night, night.copy(needMinutes = 420.0))))
        assertEquals(Result.Insufficient, evaluate(listOf(night.copy(needMinutes = null))))
    }

    @Test
    fun opposingVitalsAndEqualDisplayedSleepResolveWithoutGuidance() {
        val current = night.copy(asleepMinutes = 479.8, hrv = 100.0)
        assertEquals(Result.NoMatch, evaluate(baseline + current))
    }

    @Test
    fun impossibleAsleepDurationAndVitalsAreUnavailable() {
        val malformed = night.copy(asleepMinutes = 500.0, needMinutes = 540.0, hrv = 0.1, restingHr = 900)
        assertEquals(Result.Insufficient, evaluate(baseline + malformed))
    }
}
