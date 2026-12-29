package com.mova.analytics.recommendation

import com.mova.analytics.ReadinessEngine
import com.mova.analytics.recommendation.DailyRecommendations.Night
import com.mova.analytics.recommendation.DailyRecommendations.Result
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import java.util.Locale

/**
 * Pins [DailyRecommendations.evaluate] against the Swift
 * `StrandAnalytics.DailyRecommendations` twin BY ORACLE: the expected lines below are the verbatim
 * stdout of `Tools/RecommendationOracle` (`cd Tools/RecommendationOracle && swift run`) run against
 * the same fixture spread — the spec-019 test fixtures plus determinism/ordering variants. Regenerate
 * the literal from the Swift side; never edit it to make this pass.
 */
class DailyRecommendationsSwiftOracleTest {

    private val zone = ZoneOffset.UTC
    private val day = LocalDate.parse("2026-12-11")
    private val now = Instant.parse("2026-12-11T12:00:00Z")
    private val night = Night("whoop", day, now.minusSeconds(43_200), now.minusSeconds(14_400),
                              400.0, 480.0, 32.0, 72)
    private val baseline = (1L..14L).map { offset ->
        night.copy(
            wakeDay = day.minusDays(offset),
            startedAt = night.startedAt.minusSeconds(offset * 86_400),
            endedAt = night.endedAt.minusSeconds(offset * 86_400),
            hrv = 60.0 + offset % 3,
            restingHr = 50 + (offset % 3).toInt(),
        )
    }

    private fun pair(ev: ReadinessEngine.Evidence): String =
        (ev as? ReadinessEngine.Evidence.MetricVsBaseline)
            ?.let { String.format(Locale.US, "%.4f:%.4f", it.value, it.baseline) } ?: "nil"

    private fun describe(r: Result): String = when (r) {
        Result.Insufficient -> "insufficient"
        Result.NoMatch -> "noMatch"
        is Result.SleepOpportunity -> "sleepOpportunity(${r.night.wakeDay})"
        is Result.ActivityCheckIn ->
            "activityCheckIn(${r.night.wakeDay},${r.baselineStart},${r.baselineEnd}," +
                "hrv=${pair(r.hrv)},rhr=${pair(r.restingHr)})"
    }

    private fun show(rows: List<Night>): String =
        describe(DailyRecommendations.evaluate(now, zone, day, rows))

    @Test
    fun evaluateMatchesSwiftOracleOutput() {
        val current = night.copy(asleepMinutes = 480.0)
        val malformed = night.copy(asleepMinutes = 500.0, needMinutes = 540.0, hrv = 0.1, restingHr = 900)
        val actual = listOf(
            show(baseline + night),
            show((baseline + night).reversed() + night),
            show(baseline + current),
            show(baseline.map { it.copy(sourceId = "other") } + current),
            show(emptyList()),
            show(baseline),
            show(listOf(night.copy(endedAt = now.plusSeconds(1)))),
            show(listOf(night, night.copy(needMinutes = 420.0))),
            show(listOf(night.copy(needMinutes = null))),
            show(baseline + night.copy(asleepMinutes = 479.8, hrv = 100.0)),
            show(baseline + malformed),
        )
        assertEquals(expected, actual)
    }

    private val expected = listOf(
        "sleepOpportunity(2026-12-11)",
        "sleepOpportunity(2026-12-11)",
        "activityCheckIn(2026-12-11,2026-11-11,2026-12-10,hrv=32.0000:61.1842,rhr=72.0000:51.1892)",
        "insufficient",
        "insufficient",
        "insufficient",
        "insufficient",
        "insufficient",
        "insufficient",
        "noMatch",
        "insufficient",
    )
}
