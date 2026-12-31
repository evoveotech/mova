package com.mova.analytics

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Kotlin twin of the macOS WatchRecoveryTests: the honesty-critical recovery-from-daily-aggregate engine
 * behind source-only Charge (Apple Watch / Health Connect / Oura-Fitbit-Garmin import, #823). A daily
 * source gives a sparse HRV + resting HR rather than the strap's dense R-R stream, so these fixtures pin the
 * BEHAVIOUR (at-baseline ~ mid, high-HRV / low-RHR -> high, thin history -> PROVISIONAL score at
 * calibrating confidence via the population prior, missing today -> null + calibrating) regardless of the
 * exact logistic constants, which are inherited unchanged from RecoveryScorer so source-only recovery and
 * strap recovery sit on the same scale.
 */
class WatchRecoveryTest {

    @Test
    fun atBaselineGivesMidRecoverySolid() {
        val hist = List(14) { 45.0 }
        val rhrHist = List(14) { 52.0 }
        val out = WatchRecovery.compute(todayHrv = 45.0, todayRhr = 52, hrvHistory = hist, rhrHistory = rhrHist)
        assertNotNull(out.recovery)
        assertTrue(out.recovery!! in 40.0..60.0)
        assertEquals(ScoreConfidence.SOLID, out.confidence)
    }

    @Test
    fun highHrvLowRhrGivesHighRecovery() {
        val hist = List(14) { 45.0 }
        val rhrHist = List(14) { 52.0 }
        val out = WatchRecovery.compute(todayHrv = 70.0, todayRhr = 46, hrvHistory = hist, rhrHistory = rhrHist)
        assertNotNull(out.recovery)
        assertTrue(out.recovery!! > 65.0)
    }

    @Test
    fun lowHrvHighRhrGivesLowRecovery() {
        val hist = List(14) { 45.0 }
        val rhrHist = List(14) { 52.0 }
        val out = WatchRecovery.compute(todayHrv = 22.0, todayRhr = 62, hrvHistory = hist, rhrHistory = rhrHist)
        assertNotNull(out.recovery)
        assertTrue(out.recovery!! < 40.0)
    }

    // --- Prior-anchored cold start ---

    /** Two nights of history: below the seed gate the population prior anchors the baseline, so the
     *  wearer gets a real provisional score — labelled calibrating, never a fabricated certainty and
     *  never a misleading blank. */
    @Test
    fun thinHistoryScoresProvisionallyAtCalibrating() {
        val out = WatchRecovery.compute(todayHrv = 45.0, todayRhr = 52, hrvHistory = listOf(45.0, 46.0), rhrHistory = listOf(52.0, 51.0))
        assertNotNull(out.recovery)
        assertTrue(out.recovery!! in 0.0..100.0)
        assertEquals(ScoreConfidence.CALIBRATING, out.confidence)
    }

    /** One SDNN night alone already scores: the prior carries the remaining weight. */
    @Test
    fun aSingleNightScoresProvisionally() {
        val out = WatchRecovery.compute(todayHrv = 45.0, todayRhr = 52, hrvHistory = listOf(45.0), rhrHistory = listOf(52.0))
        assertNotNull(out.recovery)
        assertEquals(ScoreConfidence.CALIBRATING, out.confidence)
    }

    /** Four valid nights clear the seed gate: the personal baseline stands alone and the score is
     *  real — but the watch lane's minBaselineNights (7) floor keeps the confidence CALIBRATING,
     *  since SDNN history is deliberately held to a higher bar than the strap's. */
    @Test
    fun fourValidNightsStayCalibratingUnderWatchFloor() {
        val out = WatchRecovery.compute(
            todayHrv = 45.0, todayRhr = 52,
            hrvHistory = listOf(45.0, 46.0, 44.0, 45.0), rhrHistory = listOf(52.0, 51.0, 52.0, 53.0),
        )
        assertNotNull(out.recovery)
        assertEquals(ScoreConfidence.CALIBRATING, out.confidence)
    }

    /** Seven personal nights clear the watch floor: the score now reports past calibrating. */
    @Test
    fun sevenValidNightsLiftOffCalibrating() {
        val out = WatchRecovery.compute(
            todayHrv = 45.0, todayRhr = 52,
            hrvHistory = listOf(45.0, 46.0, 44.0, 45.0, 45.0, 46.0, 44.0),
            rhrHistory = listOf(52.0, 51.0, 52.0, 53.0, 52.0, 51.0, 52.0),
        )
        assertNotNull(out.recovery)
        assertNotEquals(ScoreConfidence.CALIBRATING, out.confidence)
        assertNotEquals("seven nights is building, not trusted", ScoreConfidence.SOLID, out.confidence)
    }

    @Test
    fun missingTodayHrvCalibrates() {
        val hist = List(14) { 45.0 }
        val out = WatchRecovery.compute(todayHrv = null, todayRhr = 52, hrvHistory = hist, rhrHistory = hist)
        assertNull(out.recovery)
        assertEquals(ScoreConfidence.CALIBRATING, out.confidence)
    }

    // --- Seed gate counts ACCEPTED nights, not raw entries (fork issue #62) ---

    /**
     * Seven RAW history entries of which only four are physiologically valid clear the seed gate on
     * ACCEPTED nights: the rejected -1 / 0 / 999 readings can't buy a score early, the four real ones
     * fold a provisional personal baseline — still CALIBRATING under the watch floor.
     * Swift twin: `testSevenRawNightsWithFourValidScoreButStayCalibrating`.
     */
    @Test
    fun sevenRawNightsWithFourValidScoreButStayCalibrating() {
        val out = WatchRecovery.compute(
            todayHrv = 45.0, todayRhr = null,
            hrvHistory = listOf(45.0, 46.0, 47.0, 48.0, -1.0, 0.0, 999.0), rhrHistory = emptyList(),
        )
        assertNotNull(out.recovery)
        assertEquals(ScoreConfidence.CALIBRATING, out.confidence)
    }

    /** Seven raw entries of which only three are valid: still under the seed gate, so the prior
     *  anchors — a provisional score at calibrating, not a blank. */
    @Test
    fun sevenRawNightsWithThreeValidScoresProvisionally() {
        val out = WatchRecovery.compute(
            todayHrv = 45.0, todayRhr = null,
            hrvHistory = listOf(45.0, 46.0, 47.0, -1.0, 0.0, 999.0, 1000.0), rhrHistory = emptyList(),
        )
        assertNotNull(out.recovery)
        assertEquals(ScoreConfidence.CALIBRATING, out.confidence)
    }

    /** Nine raw entries of which exactly seven are valid -> the gate is met by accepted nights. */
    @Test
    fun nineRawNightsWithSevenValidScores() {
        val out = WatchRecovery.compute(
            todayHrv = 45.0, todayRhr = null,
            hrvHistory = listOf(45.0, 46.0, 47.0, 48.0, 45.0, 46.0, 47.0, -1.0, 999.0),
            rhrHistory = emptyList(),
        )
        assertNotNull(out.recovery)
        assertTrue(out.confidence != ScoreConfidence.CALIBRATING)
    }

    // --- The RHR term needs an honest RHR baseline (fork issue #61, reworked by the prior anchor) ---

    /**
     * An empty RHR history no longer folds the synthetic midpoint #1988 rejected — the population
     * prior anchors it, so today's reading scores against a real estimate (62 bpm centre). A 52 bpm
     * RHR is comfortably below the population centre and LIFTS the score above the HRV-only number —
     * the honest direction, and one the old fabricated-midpoint path could never produce.
     * Swift twin: `testEmptyRHRHistoryScoresAgainstThePrior`.
     *
     * The pinned literal is the Swift value, produced by a standalone oracle executable linked against
     * the production `StrandAnalytics` package (so it cannot drift from the Swift source):
     *
     *   import StrandAnalytics
     *   let hist = Array(repeating: 45.0, count: 7)
     *   print(WatchRecovery.compute(todaySDNN: 45.0, todayRHR: 52,
     *                               sdnnHistory: hist, rhrHistory: []).recovery!)
     *   // -> 70.83795324161494
     */
    @Test
    fun emptyRhrHistoryScoresAgainstThePrior() {
        val hist = List(7) { 45.0 }
        val withRhr = WatchRecovery.compute(todayHrv = 45.0, todayRhr = 52, hrvHistory = hist, rhrHistory = emptyList())
        val hrvOnly = WatchRecovery.compute(todayHrv = 45.0, todayRhr = null, hrvHistory = hist, rhrHistory = emptyList())
        assertNotNull(withRhr.recovery)
        assertNotNull(hrvOnly.recovery)
        assertTrue("a below-prior RHR must lift the score, not sit neutrally",
            withRhr.recovery!! > hrvOnly.recovery!!)
        assertEquals(70.83795324161494, withRhr.recovery!!, 1e-12)
    }

    /**
     * An RHR history that is entirely out of physiological range accepts no night at all — the same
     * prior-anchored state as an empty history, so the term contributes identically.
     */
    @Test
    fun unusableRhrHistoryScoresLikeThePriorAnchoredEmptyCase() {
        val hist = List(7) { 45.0 }
        val junk = List(7) { 300.0 }   // above restingHRCfg.maxVal (120)
        val withJunk = WatchRecovery.compute(todayHrv = 45.0, todayRhr = 52, hrvHistory = hist, rhrHistory = junk)
        val withEmpty = WatchRecovery.compute(todayHrv = 45.0, todayRhr = 52, hrvHistory = hist, rhrHistory = emptyList())
        assertNotNull(withJunk.recovery)
        assertEquals(withEmpty.recovery!!, withJunk.recovery!!, 1e-12)
    }

    /**
     * Once the RHR baseline IS personal (>= Baselines.minNightsSeed accepted nights) the prior drops
     * out entirely: a resting HR above baseline must pull the score below the HRV-only number.
     */
    @Test
    fun usableRhrHistoryStillContributes() {
        val hist = List(7) { 45.0 }
        val rhrHist = List(4) { 52.0 }   // exactly the seed gate -> provisional
        val withRhr = WatchRecovery.compute(todayHrv = 45.0, todayRhr = 62, hrvHistory = hist, rhrHistory = rhrHist)
        val hrvOnly = WatchRecovery.compute(todayHrv = 45.0, todayRhr = null, hrvHistory = hist, rhrHistory = rhrHist)
        assertNotNull(withRhr.recovery)
        assertNotNull(hrvOnly.recovery)
        assertTrue(withRhr.recovery!! < hrvOnly.recovery!! - 1.0)
    }
}
