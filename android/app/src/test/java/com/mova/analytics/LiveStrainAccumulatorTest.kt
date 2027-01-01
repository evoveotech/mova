package com.mova.analytics

import com.mova.data.HrSample
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * spec 036 FR-16 — the incremental `LiveStrainAccumulator` must produce the same live strain the
 * batch `strain` fold produced: per-sample durations are the gap to the NEXT sample (clamped,
 * fallback on a zero gap) and the tail reuses the gap before it, so appending only rewrites the
 * previous tail's term. These fixtures pin that on a deliberately NON-uniform stream — 1 s live
 * gaps, 30 s banked cadence, a dropout wider than `maxSampleGapMin`, and a zero-gap duplicate —
 * the shapes a real workout feed actually emits.
 *
 * Twin of Swift `LiveStrainAccumulatorTests` — same fixtures, same tolerances.
 */
class LiveStrainAccumulatorTest {

    private val rest = 60.0
    private val max = 190.0

    /** ~700 samples → over the dense minReadings gate so `strain` isn't null. Same layout as Swift. */
    private fun stream(): List<HrSample> {
        var ts = 1000L
        val out = mutableListOf<HrSample>()
        for (i in 0 until 700) {
            val gap = when (i % 50) {
                10 -> 30L     // banked cadence
                25 -> 300L    // dropout wider than maxSampleGapMin (120 s)
                40 -> 0L      // zero-gap duplicate — credited fallbackSampleMin
                else -> 1L    // live 1 Hz
            }
            ts += gap
            out.add(HrSample(deviceId = "t", ts = ts, bpm = 100 + (i % 70)))
        }
        return out
    }

    private fun feed(hr: List<HrSample>, method: StrainScorer.Method) =
        StrainScorer.LiveStrainAccumulator(maxHR = max, restingHR = rest,
            method = method, sex = "male").also { acc ->
            for (s in hr) acc.append(ts = s.ts, bpm = s.bpm)
        }

    /** The incremental fold's TRIMP equals the batch fold's — tolerance for summation-order
     *  last-ulp drift only (the accumulator rewrites the previous tail's term). */
    @Test
    fun `incremental trimp matches batch fold`() {
        val hr = stream()
        val acc = feed(hr, StrainScorer.Method.EDWARDS)
        val batch = StrainScorer.edwardsTRIMP(
            hr, rest, max - rest, StrainScorer.sampleDurationsMinutes(hr))
        assertEquals(acc.trimp, batch, max * 1e-9)
    }

    /** The reported strain equals `strain` on the same window — same gates, same log map. */
    @Test
    fun `incremental strain matches batch edwards`() {
        val hr = stream()
        val acc = feed(hr, StrainScorer.Method.EDWARDS)
        val batch = StrainScorer.strain(hr, maxHR = max, restingHR = rest,
            method = StrainScorer.Method.EDWARDS, sex = "male")
        assertNotNull(acc.strain)
        assertEquals(acc.strain!!, batch!!, max * 1e-9)
    }

    /** Same equivalence under Banister — the floored-excess term is rewritten identically. */
    @Test
    fun `incremental strain matches batch banister`() {
        val hr = stream()
        val acc = feed(hr, StrainScorer.Method.BANISTER)
        val batch = StrainScorer.strain(hr, maxHR = max, restingHR = rest,
            method = StrainScorer.Method.BANISTER, sex = "male")
        assertNotNull(acc.strain)
        assertEquals(acc.strain!!, batch!!, max * 1e-9)
    }

    /** `folding` — the rehydrate/config-change rebuild — reaches the same state as appends. */
    @Test
    fun `folding init matches append feed`() {
        val hr = stream()
        val appended = feed(hr, StrainScorer.Method.EDWARDS)
        val folded = StrainScorer.LiveStrainAccumulator.folding(
            hr, maxHR = max, restingHR = rest, method = StrainScorer.Method.EDWARDS, sex = "male")
        assertEquals(appended.count, folded.count)
        assertEquals(appended.trimp, folded.trimp, max * 1e-9)
    }

    /** Below the dense/sparse gates the accumulator refuses like `strain` — null, never a fake 0. */
    @Test
    fun `below gates refuses`() {
        val acc = StrainScorer.LiveStrainAccumulator(maxHR = max, restingHR = rest)
        assertNull(acc.strain)
        var ts = 0L
        for (i in 0..StrainScorer.minSparseReadings) {
            ts += 1
            acc.append(ts = ts, bpm = 150)
        }
        assertNull(acc.strain)
        // And a too-low maxHR (HRR <= 0) refuses even with a dense stream.
        val low = StrainScorer.LiveStrainAccumulator(maxHR = 50.0, restingHR = rest)
        for (s in stream()) low.append(ts = s.ts, bpm = s.bpm)
        assertNull(low.strain)
    }
}
