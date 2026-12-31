package com.mova.analytics

import com.mova.data.DailyMetric
import com.mova.data.HrSample
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Kotlin twin of the macOS IntelligenceWatchRecoveryTests: the source-only Charge fold (#823). An
 * import-only user (Health Connect / Oura-Fitbit-Garmin / Apple Health) has DAILY aggregates (HRV + resting
 * HR, recovery null) but no raw stream, so the raw-HR scoring loop never scores their days.
 * [IntelligenceEngine.watchRecoveries] folds the TRAILING HRV+RHR history into the cross-lane
 * [WatchRecovery] engine and writes a recovery + confidence per day — thin history scores
 * provisionally against the population prior (marked CALIBRATING) rather than returning null, and the
 * personal baseline takes over as nights accumulate. Pure (no Room) , the SAME logic analyzeRecent
 * ships per day.
 */
class IntelligenceWatchRecoveryTest {

    private fun importRow(day: String, hrv: Double?, rhr: Int?) = DailyMetric(
        deviceId = "oura-import", day = day, avgHrv = hrv, restingHr = rhr, recovery = null,
    )

    @Test
    fun tenImportDaysGiveLatestDayANonCalibratingRecovery() {
        val rows = (1..10).map { importRow("2026-06-%02d".format(it), 50.0, 50) }
        val scored = IntelligenceEngine.watchRecoveries(rows)

        assertEquals(10, scored.size)
        val latest = scored.last()
        assertEquals("2026-06-10", latest.day)
        assertNotNull("an import-only day with enough history must score a Charge (#823)", latest.recovery)
        assertFalse(latest.confidence == ScoreConfidence.CALIBRATING)
    }

    @Test
    fun earlyDaysScoreProvisionallyButStayCalibrating() {
        val rows = (1..10).map { importRow("2026-06-%02d".format(it), 50.0, 50) }
        val scored = IntelligenceEngine.watchRecoveries(rows)
        // Prior-anchored: day 1 (zero priors) and day 2 (one prior) already produce a provisional
        // score instead of a blank, but confidence holds CALIBRATING until 7 personal nights
        // (WatchRecovery.minBaselineNights — the watch lane's stricter bar).
        assertNotNull(scored[0].recovery)
        assertEquals(ScoreConfidence.CALIBRATING, scored[0].confidence)
        assertNotNull(scored[1].recovery)
        assertEquals(ScoreConfidence.CALIBRATING, scored[1].confidence)
    }

    @Test
    fun strapScoredDayIsSkipped() {
        val rows = (1..10).map { importRow("2026-06-%02d".format(it), 50.0, 50) }
        val scored = IntelligenceEngine.watchRecoveries(rows, strapRecoveryDays = setOf("2026-06-10"))
        assertEquals(9, scored.size)
        assertTrue(scored.none { it.day == "2026-06-10" })
    }

    @Test
    fun sparseImportScoresProvisionallyNeverSilently() {
        // Three sparse days: every day now gets a provisional (prior-anchored) score — the P0 fix —
        // but every one reports CALIBRATING, so the provisional number is never shown as trusted.
        val rows = (1..3).map { importRow("2026-06-%02d".format(it), 50.0, 50) }
        val scored = IntelligenceEngine.watchRecoveries(rows)
        assertTrue(scored.all { it.recovery != null })
        assertTrue(scored.all { it.confidence == ScoreConfidence.CALIBRATING })
    }

    @Test
    fun unorderedInputIsSortedBeforeFolding() {
        val ordered = (1..10).map { importRow("2026-06-%02d".format(it), 50.0, 50) }
        val scored = IntelligenceEngine.watchRecoveries(ordered.shuffled())
        assertEquals(ordered.map { it.day }, scored.map { it.day })
        assertNotNull(scored.last().recovery)
    }

    @Test
    fun sameSourceMergeFillsOnlyMissingMeasurements() {
        val scan = DailyMetric(
            deviceId = "my-whoop-mova", day = "2026-12-08", totalSleepMin = 410.0, strain = 8.0,
        )
        val aggregate = DailyMetric(
            deviceId = "my-whoop-mova", day = "2026-12-08", totalSleepMin = 420.0, efficiency = 0.8,
            deepMin = 80.0, remMin = 90.0, lightMin = 250.0, restingHr = 52, avgHrv = 55.0,
            recovery = 74.0, strain = 9.0, steps = 5_000,
        )
        val merged = with(IntelligenceEngine) { scan.fillingMissingMeasurementsFrom(aggregate) }
        assertEquals(410.0, merged.totalSleepMin!!, 0.0)
        assertEquals(0.8, merged.efficiency!!, 0.0)
        assertEquals(52, merged.restingHr)
        assertEquals(55.0, merged.avgHrv!!, 0.0)
        assertEquals(74.0, merged.recovery!!, 0.0)
        assertEquals("the scan's existing Effort wins over the aggregate row", 8.0, merged.strain!!, 0.0)
        assertEquals(5_000, merged.steps)
    }

    @Test
    fun importedEffortUsesMeasuredHeartRateOnly() {
        val day = "2026-12-08"
        val start = AnalyticsEngine.dayStartUtcSeconds(day)
        val sustained = (start until start + 1_800 step 60).map { HrSample(deviceId = "apple-health", ts = it, bpm = 135) }
        assertNotNull(
            IntelligenceEngine.importedEffort(
                samples = sustained,
                day = day,
                tzOffsetSeconds = 0,
                maxHR = null,
                restingHR = 52.0,
                sex = "male",
                method = StrainScorer.Method.EDWARDS,
            ),
        )

        val isolated = (start until start + 300 step 60).map { HrSample(deviceId = "apple-health", ts = it, bpm = 135) }
        assertNull(
            IntelligenceEngine.importedEffort(
                samples = isolated,
                day = day,
                tzOffsetSeconds = 0,
                maxHR = null,
                restingHR = 52.0,
                sex = "male",
                method = StrainScorer.Method.EDWARDS,
            ),
        )
    }

    @Test
    fun importedEffortHonoursTheLocalDayWindow() {
        val day = "2026-12-08"
        val utcStart = AnalyticsEngine.dayStartUtcSeconds(day)
        val offset = 5_400L // UTC+01:30: local midnight is 22:30 the previous UTC day.
        val localStart = utcStart - offset
        val inside = (localStart until localStart + 1_800 step 60).map { HrSample(deviceId = "apple-health", ts = it, bpm = 135) }
        assertNotNull(
            IntelligenceEngine.importedEffort(
                samples = inside,
                day = day,
                tzOffsetSeconds = offset,
                maxHR = null,
                restingHR = 52.0,
                sex = "male",
                method = StrainScorer.Method.EDWARDS,
            ),
        )
        val utcOnly = ((localStart - 1_800) until localStart step 60).map { HrSample(deviceId = "apple-health", ts = it, bpm = 135) }
        assertNull(
            IntelligenceEngine.importedEffort(
                samples = utcOnly,
                day = day,
                tzOffsetSeconds = offset,
                maxHR = null,
                restingHR = 52.0,
                sex = "male",
                method = StrainScorer.Method.EDWARDS,
            ),
        )
    }

}
