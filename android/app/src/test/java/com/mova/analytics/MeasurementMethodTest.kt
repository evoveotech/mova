package com.mova.analytics

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Tests for the measurement-method machinery that replaced #459's `deviceEraEpoch`/`brandBucket`:
 * `Baselines.measurementMethodBucket` (source id -> method tag) and `Baselines.applyPrior` (the
 * population-prior blend that anchors a baseline while its own-method history is below
 * `minNightsSeed`). Mirrors the Swift `MeasurementMethodTests` so both platforms bucket and blend
 * identically.
 */
class MeasurementMethodTest {

    // ---- measurementMethodBucket ------------------------------------------------------------------

    /** Every WHOOP-origin id — the "my-whoop" seed, a registry "whoop-<id>", and the computed
     *  "my-whoop-mova" namespace — is the same RR sensor method and buckets together. */
    @Test fun whoopIdsCollapseToOneMethod() {
        assertEquals("whoop", Baselines.measurementMethodBucket("my-whoop"))
        assertEquals("whoop", Baselines.measurementMethodBucket("my-whoop-mova"))
        assertEquals("whoop", Baselines.measurementMethodBucket("whoop-AA:BB:CC:DD:EE:FF"))
        assertEquals("whoop", Baselines.measurementMethodBucket("whoop-EA:DC:0C:67:20:04-mova"))
    }

    /** The watch/health-aggregator streams are their OWN methods — unlike #459's coarse brand bucket
     *  (which folded apple-health under "whoop"), a night measured by watch R-R is a different scale
     *  and folds separately. */
    @Test fun healthAggregatorsAreDistinctMethods() {
        assertEquals("apple-health", Baselines.measurementMethodBucket("apple-health"))
        assertEquals("health-connect", Baselines.measurementMethodBucket("health-connect"))
    }

    @Test fun otherWearableBrandsAreDistinctMethods() {
        assertEquals("oura", Baselines.measurementMethodBucket("oura-2H3B2405003655"))
        assertEquals("oura", Baselines.measurementMethodBucket("oura-import"))
        assertEquals("fitbit", Baselines.measurementMethodBucket("fitbit-import"))
        assertEquals("garmin", Baselines.measurementMethodBucket("garmin-import"))
    }

    /** An unknown source conservatively keeps its own bucket: isolation can only under-share a
     *  baseline, never mix scales. */
    @Test fun unknownIdsKeepTheirOwnBucket() {
        assertEquals("other:polar-h10-xyz", Baselines.measurementMethodBucket("polar-h10-xyz"))
        assertEquals("other:xiaomi-band-9", Baselines.measurementMethodBucket("xiaomi-band-9"))
    }

    // ---- applyPrior --------------------------------------------------------------------------------

    private val prior = Baselines.MetricPrior(mean = 40.0, spread = 16.0)
    private val hrvCfg = Baselines.hrvCfg

    /** n=0: the blended state is exactly the prior — a first-ever night's score is anchored on the
     *  population estimate, not the rejected synthetic config midpoint. */
    @Test fun emptyHistoryBlendsToThePriorExactly() {
        val fold = Baselines.applyPrior(Baselines.foldHistory(emptyList(), hrvCfg), prior)
        assertTrue(fold.priorAnchored)
        assertTrue(fold.scoreable)
        assertFalse(fold.usable)
        assertEquals(0, fold.nValid)
        assertEquals(BaselineStatus.CALIBRATING, fold.status) // the prior anchors the VALUE, never the evidence count
        assertEquals(40.0, fold.baseline, 1e-9)
        assertEquals(16.0, fold.spread, 1e-9)
    }

    /** The blend supplies exactly the missing weight: (n·b + (seed−n)·μ₀)/seed, prior-only at n=0 and
     *  exactly the personal fold at n = minNightsSeed. */
    @Test fun theBlendWeightsPersonalThenPrior() {
        val seed = Baselines.minNightsSeed.toDouble()
        for (n in 1 until Baselines.minNightsSeed) {
            val values = List(n) { 60.0 as Double? }
            val personal = Baselines.foldHistory(values, hrvCfg)
            val blended = Baselines.applyPrior(Baselines.foldHistory(values, hrvCfg), prior)
            val w = seed - n
            assertEquals("n=$n", (n * personal.baseline + w * prior.mean) / seed,
                blended.baseline, 1e-9)
            assertEquals("n=$n", (n * personal.spread + w * prior.spread) / seed,
                blended.spread, 1e-9)
            assertTrue(blended.priorAnchored)
        }
    }

    /** At and past the seed gate the prior adds NOTHING — an established baseline is byte-identical
     *  to the pre-prior fold. */
    @Test fun thePriorAddsNothingAtOrPastTheSeedGate() {
        for (n in listOf(Baselines.minNightsSeed, Baselines.minNightsSeed + 3, 21)) {
            val values = (0 until n).map { (35 + it % 11).toDouble() as Double? }
            assertEquals("n=$n must fold identically with and without the prior",
                Baselines.foldHistory(values, hrvCfg),
                Baselines.applyPrior(Baselines.foldHistory(values, hrvCfg), prior))
        }
    }

    /** A null prior is a no-op: `foldHistory` without it keeps the pre-prior contract exactly. */
    @Test fun nullPriorIsANoOp() {
        val values = listOf(45.0, null, 47.0)
        assertEquals(Baselines.foldHistory(values, hrvCfg),
            Baselines.applyPrior(Baselines.foldHistory(values, hrvCfg), null))
        assertFalse(Baselines.applyPrior(Baselines.foldHistory(values, hrvCfg), null).priorAnchored)
    }

    /** Missing nights still count against the personal total but don't pull the blend: n is the
     *  VALID count, so nulls hold the blend nearer the prior. */
    @Test fun missingNightsDoNotAdvanceThePersonalWeight() {
        val blended = Baselines.applyPrior(Baselines.foldHistory(listOf(60.0, null, null), hrvCfg), prior)
        assertEquals(1, blended.nValid)
        assertEquals((60.0 + 3 * prior.mean) / 4.0, blended.baseline, 1e-9)
        assertTrue(blended.priorAnchored)
    }
}
