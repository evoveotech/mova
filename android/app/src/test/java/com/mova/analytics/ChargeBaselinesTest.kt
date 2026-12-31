package com.mova.analytics

import com.mova.data.DailyMetric
import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Which nights the Charge baselines are folded from (#2525 + measurement-method isolation).
 *
 * The defect these pin: vendor-imported nightly values and MOVA's own computed values are different
 * measurement methods on different scales (a WHOOP export's HRV ~65–121 ms vs MOVA whole-night RMSSD
 * ~20–46 ms), and the old seeded merge folded them together — every own night read ~3–5 σ low and
 * Charge collapsed to ~0. The fix partitions the fold per measurement-method tag and anchors
 * cold-start on the method's population prior instead of on incompatible history.
 * Byte-identical twin of the Swift `ChargeBaselinesTests` (same cases, same oracle literal).
 */
class ChargeBaselinesTest {

    private val hrvCfg = Baselines.hrvCfg
    private val rhrCfg = Baselines.restingHRCfg

    private fun dayKey(epochDay: Int): String = LocalDate.ofEpochDay(epochDay.toLong()).toString()

    /** 2026-09-30 as a day count from 1970-01-01. */
    private val anchorEpochDay = 20_726
    private val anchor = dayKey(anchorEpochDay)

    private val whoop = "whoop"          // the strap's method tag
    private val watch = "apple-health"   // a second method's tag

    /** [count] consecutive nights ending [endBack] days before the anchor, all at [value], under [tag]. */
    private fun run(count: Int, endBack: Int, value: Double?, tag: String = whoop) =
        (0 until count).map { i ->
            Triple(dayKey(anchorEpochDay - endBack - (count - 1 - i)), value, tag)
        }

    private fun histories(
        own: List<Triple<String, Double?, String>>,
        cfg: MetricCfg = hrvCfg,
        epoch: Double = 0.0,
    ) = ChargeBaselines.ownHistories(own, anchor, cfg, epoch)

    @Test fun theAnchorIsTheDayItClaims() {
        assertEquals("2026-09-30", anchor)
    }

    // ---- the window ---------------------------------------------------------------------------------

    /** The window holds the anchor and the 20 days before it; the 21st day back and any later day are out. */
    @Test fun theWindowKeepsTwentyOneCalendarDaysEndingOnTheAnchor() {
        val own = listOf(
            Triple(dayKey(anchorEpochDay - 21), 50.0, whoop),
            Triple(dayKey(anchorEpochDay - 20), 51.0, whoop),
            Triple(anchor, 52.0, whoop),
            Triple(dayKey(anchorEpochDay + 1), 53.0, whoop),
        )
        val h = histories(own).getValue(whoop)
        assertEquals(listOf("2026-09-10", "2026-09-30"), h.dayKeys)
        assertEquals(listOf(51.0, 52.0), h.values)
        assertEquals(whoop, h.tag)
    }

    /** A null value registers the day as a missing night — it reaches the fold as a gap, not an absence. */
    @Test fun aNightWithoutAValueStillRegistersTheDay() {
        val h = histories(run(2, 1, 50.0) + run(1, 0, null)).getValue(whoop)
        assertEquals(3, h.dayKeys.size)
        assertEquals(null, h.values.last())
        assertEquals(2, h.ownValidNights)
    }

    /** A repeated (day, tag) pair keeps the last value — deterministic regardless of input order. */
    @Test fun aRepeatedDayKeepsItsLastValue() {
        val own = listOf(Triple(anchor, 48.0, whoop), Triple(anchor, 62.0, whoop))
        assertEquals(listOf(62.0), histories(own).getValue(whoop).values)
    }

    /** Nights before the recalibration epoch are dropped by the fold, so they do not count as valid. */
    @Test fun nightsBeforeTheEpochDoNotCountAsValid() {
        val epoch = (anchorEpochDay - 9).toDouble() * 86_400   // the last ten own nights survive
        val h = histories(run(30, 0, 60.0), epoch = epoch).getValue(whoop)
        assertEquals("in-window days still register — the fold drops them, not the report",
            21, h.dayKeys.size)
        assertEquals(10, h.ownValidNights)
    }

    /** Nothing that cannot be placed on the calendar is folded. */
    @Test fun unparseableKeysAreDroppedAndAnUnparseableAnchorYieldsNothing() {
        val own = listOf(Triple("garbage", 50.0, whoop), Triple(anchor, 51.0, whoop))
        assertEquals(listOf(anchor), histories(own).getValue(whoop).dayKeys)
        assertTrue(ChargeBaselines.ownHistories(own, "not-a-day", hrvCfg, 0.0).isEmpty())
    }

    // ---- method isolation (the reported defect) ------------------------------------------------------

    /** The same days under two method tags produce two independent histories — a night's value only
     *  ever folds under the method that measured it. */
    @Test fun eachMethodTagFoldsItsOwnNightsOnly() {
        val hs = histories(run(10, 0, 30.0, whoop) + run(10, 5, 65.0, watch))
        assertEquals(setOf(whoop, watch), hs.keys)
        assertEquals(List(10) { 30.0 }, hs.getValue(whoop).values.filterNotNull())
        assertEquals(List(10) { 65.0 }, hs.getValue(watch).values.filterNotNull())
    }

    /** The production regression: own whole-night RMSSD ~20–46 ms (tag `whoop`) previously folded WITH
     *  WHOOP-exported vendor HRV ~65–121 ms into one baseline ≈ 75–80 ms, so every own night read
     *  ~3–5 σ low and Charge rendered 0. Now the vendor method cannot reach the own fold at all: the
     *  strap's baseline sits on the strap's own scale and a normal own night scores mid-range. */
    @Test fun vendorScaleValuesNeverContaminateTheOwnFold() {
        // Eleven valid own nights at the reported MOVA scale (under the 14-night trust gate — exactly
        // the failing window in the report).
        val ownHrv = listOf(20.3, 45.7, 22.8, 31.0, 38.4, 27.5, 41.2, 33.6, 25.9, 44.0, 29.7)
        val own = ownHrv.mapIndexed { i, v ->
            Triple(dayKey(anchorEpochDay - (ownHrv.size - 1 - i)), v, whoop)
        }
        val h = histories(own).getValue(whoop)
        val fold = Baselines.foldHistory(h.values, h.dayKeys, hrvCfg, 0.0)
        assertTrue("the baseline sits on the MOVA scale (~30 ms), never dragged toward the vendor's ~75–80",
            fold.baseline < 50.0)
        assertTrue(kotlin.math.abs(Baselines.deviation(30.0, fold).z) < 1.5)

        // Contrast with the defect itself: folding those same own nights TOGETHER with vendor-scale
        // values (what the removed seeded merge did) produces the contaminated baseline.
        val contaminatedValues = ownHrv.map { it as Double? }.toMutableList()
        val contaminatedKeys = h.dayKeys.toMutableList()
        for (i in 0 until 18) {
            contaminatedValues.add(0, 65.0 + (i * 3 % 57))
            contaminatedKeys.add(0, dayKey(anchorEpochDay - 11 - i))
        }
        val contaminated = Baselines.foldHistory(contaminatedValues, contaminatedKeys, hrvCfg, 0.0)
        assertTrue("sanity: the old merge really does inflate the baseline", contaminated.baseline > 55.0)
        assertTrue("sanity: and reads a normal own night as a large negative deviation",
            kotlin.math.abs(Baselines.deviation(30.0, contaminated).z) > 2.0)
    }

    /** A repair pass folds the same in-window days as the 21-day tick — method isolation does not change
     *  which pass ran last. */
    @Test fun aRepairPassFoldsTheSameInWindowDays() {
        val all = run(60, 0, 45.0).toMutableList()
        for (i in 0 until 60 step 9) { all[i] = all[i].copy(second = null) }
        assertEquals(histories(all)[whoop], histories(all.takeLast(21))[whoop])
    }

    // ---- cold start (population prior) ---------------------------------------------------------------

    /** With no personal nights the resolved baselines are prior-anchored: scoreable immediately, the
     *  prior's mean and spread, nValid still 0 (the prior anchors the VALUE — it never fakes evidence). */
    @Test fun noHistoryResolvesAPriorAnchoredBaseline() {
        val r = ChargeBaselines.resolveMethod(emptyList(), emptyMap(), whoop,
            anchorDay = anchor, hrvEpoch = 0.0, recoveryEpoch = 0.0)
        assertEquals(whoop, r.tag)
        for (base in listOf(r.hrv, r.restingHR, r.resp)) {
            assertTrue(base.priorAnchored)
            assertTrue(base.scoreable)
            assertFalse("the prior anchors the value; it must not pretend to be personal evidence", base.usable)
            assertEquals(0, base.nValid)
        }
        assertEquals(Baselines.metricPriors.getValue("hrv").mean, r.hrv.baseline, 1e-9)
    }

    /** 1–3 valid own nights blend prior + personal evidence; at `minNightsSeed` the blend is exactly the
     *  personal fold (`priorAnchored` clears) — the progressive handoff the spec requires. */
    @Test fun thePriorBlendHandsOverAtTheSeedGate() {
        val prior = Baselines.metricPriors.getValue("hrv")
        for (n in 0..Baselines.minNightsSeed) {
            val h = histories(run(n, 0, 60.0))[whoop]
            val fold = Baselines.applyPrior(
                Baselines.foldHistory(h?.values ?: emptyList(), h?.dayKeys ?: emptyList(),
                    hrvCfg, 0.0), prior)
            assertEquals(n, fold.nValid)
            if (n < Baselines.minNightsSeed) {
                assertTrue("n=$n must stay prior-anchored", fold.priorAnchored)
                assertTrue(fold.scoreable)
            } else {
                assertFalse("at the seed gate the prior adds nothing", fold.priorAnchored)
                assertTrue(fold.usable)
            }
        }
        // n=1: the blend is exactly (1·own + 3·prior)/4.
        val h = histories(run(1, 0, 60.0)).getValue(whoop)
        val fold = Baselines.applyPrior(
            Baselines.foldHistory(h.values, h.dayKeys, hrvCfg, 0.0), prior)
        assertEquals((60.0 + 3 * prior.mean) / 4.0, fold.baseline, 1e-9)
    }

    // ---- legacy signatures (signature-stable companions kept for the declared pair) -------------------

    /** The pre-method-isolation `history(imported, …)` signature folds own nights only: imported rows
     *  are a different measurement method and are counted in `importedNights`, never folded. */
    @Test fun historyIgnoresImportedRowsUnderMethodIsolation() {
        val imported = run(18, 0, 80.0).map { it.first to it.second }
        val own = run(4, 0, 30.0).map { it.first to it.second }
        val h = ChargeBaselines.history(
            imported = imported, own = own, anchorDay = anchor,
            cfg = hrvCfg, baselineEpoch = 0.0,
        )
        assertEquals(4, h.dayKeys.size)
        assertEquals(4, h.ownValidNights)
        assertFalse("vendor nights never seed an own-method fold", h.seededByImport)
        assertEquals("seen but not folded — diagnostic only", 18, h.importedNights)
    }

    // ---- Resolved (the dashboard's view) --------------------------------------------------------------

    private fun row(back: Int, rhr: Int?, hrv: Double? = 50.0) = DailyMetric(
        deviceId = "my-whoop-mova", day = dayKey(anchorEpochDay - back),
        restingHr = rhr, avgHrv = hrv,
    )

    /** Resting HR follows the Charge-wide recalibration epoch in the dashboard as it does in the engine. */
    @Test fun resolveFoldsRestingHROnTheRecoveryEpoch() {
        val own = (0 until 20).map { row(it, rhr = if (it < 5) 50 else 60) }
        val epoch = (anchorEpochDay - 4).toDouble() * 86_400
        val r = ChargeBaselines.resolveMethod(own, emptyMap(), whoop,
            anchorDay = anchor, hrvEpoch = 0.0, recoveryEpoch = epoch)
        assertEquals(5, r.restingHR.nValid)
        assertEquals(50.0, r.restingHR.baseline, 1e-9)
        assertEquals(20, r.hrv.nValid)
    }

    /** The resolved tag defaults to the method that owns the NEWEST in-window own night — a surface
     *  asking for "today's baseline" gets the method that measured it. `forTag` overrides. */
    @Test fun resolvePicksTheTagOfTheNewestNightAndForTagOverrides() {
        // strap nights up to 3 days back, then a watch night on the anchor.
        val own = (1..10).map { row(it, rhr = 55, hrv = 40.0) } + row(0, rhr = 58, hrv = 44.0)
        val sources = HashMap<String, String>()
        for (m in own.dropLast(1)) { sources[m.day] = "my-whoop" }
        sources[own.last().day] = "apple-health"

        val newest = ChargeBaselines.resolveMethod(own, sources, whoop,
            anchorDay = anchor, hrvEpoch = 0.0, recoveryEpoch = 0.0)
        assertEquals(watch, newest.tag)
        assertEquals("the watch-method fold holds only the watch-owned night",
            listOf(44.0), newest.hrvHistory.values.filterNotNull())

        val forced = ChargeBaselines.resolveMethod(own, sources, whoop, forTag = whoop,
            anchorDay = anchor, hrvEpoch = 0.0, recoveryEpoch = 0.0)
        assertEquals(whoop, forced.tag)
        assertEquals(10, forced.hrv.nValid)
        assertEquals(40.0, forced.hrv.baseline, 1e-9)
    }

    /** A day without provenance falls back to the default tag — old rows written before provenance
     *  existed still fold under the strap's method. */
    @Test fun daysWithoutProvenanceFoldUnderTheDefaultTag() {
        val own = (0 until 5).map { row(it, rhr = 55, hrv = 40.0) }
        val r = ChargeBaselines.resolveMethod(own, emptyMap(), whoop,
            anchorDay = anchor, hrvEpoch = 0.0, recoveryEpoch = 0.0)
        assertEquals(whoop, r.tag)
        assertEquals(5, r.hrv.nValid)
    }

    // ---- diagnostic line -------------------------------------------------------------------------------

    @Test fun logLineNamesEachMetricsComposition() {
        val thin = ChargeBaselines.History(emptyList(), emptyList(), false, 9, 0)
        val deep = ChargeBaselines.History(emptyList(), emptyList(), false, 45, 0)
        assertEquals(
            "charge baseline anchor=2026-09-30 window=21d " +
                "hrv=own/45 rhr=own/9 resp=own/45 skin=own/45",
            ChargeBaselines.logLine("2026-09-30", deep, thin, deep, deep),
        )
    }

    // ---- oracle (shared with Swift) --------------------------------------------------------------------

    /** The same deterministic spread the Swift twin generates; both assert the same literal, so either
     *  side drifting fails its own suite. */
    private fun oracleLines(): List<String> {
        var s = 2525L
        fun next(): Int {
            s = s * 6_364_136_223_846_793_005L + 1_442_695_040_888_963_407L
            return (s ushr 33).toInt()
        }
        val tags = listOf("whoop", "apple-health", "oura")
        val lines = ArrayList<String>()
        for (c in 0 until 40) {
            val anchorDay = 20_089 + next() % 400
            val own = ArrayList<Triple<String, Double?, String>>()
            val nOwn = next() % 30
            val ownEndBack = next() % 10
            for (i in 0 until nOwn) {
                val value: Double? = if (next() % 8 == 0) null else 35 + (next() % 80).toDouble() / 2
                own.add(Triple(dayKey(anchorDay - ownEndBack - (nOwn - 1 - i)), value, tags[next() % tags.size]))
            }
            if (next() % 7 == 0) own.add(Triple(dayKey(anchorDay + 1), 50.0, tags[0]))
            val epoch = if (next() % 5 == 0) (anchorDay - next() % 60).toDouble() * 86_400 else 0.0
            val hs = ChargeBaselines.ownHistories(own, dayKey(anchorDay), Baselines.hrvCfg, epoch)
            for (tag in hs.keys.sorted()) {
                val h = hs.getValue(tag)
                val present = h.values.filterNotNull()
                val sum = String.format(java.util.Locale.ROOT, "%.1f", present.sum())
                lines.add(
                    "c=$c tag=$tag anchor=${dayKey(anchorDay)} n=${h.dayKeys.size} " +
                        "first=${h.dayKeys.firstOrNull() ?: "-"} last=${h.dayKeys.lastOrNull() ?: "-"} " +
                        "own=${h.ownValidNights} nils=${h.values.size - present.size} sum=$sum",
                )
            }
        }
        return lines
    }

    @Test fun oracleSpread() {
        assertEquals(oracleLiteral, oracleLines().joinToString("\n"))
    }

    private val oracleLiteral = """
        c=0 tag=apple-health anchor=2026-01-25 n=3 first=2026-01-18 last=2026-01-21 own=3 nils=0 sum=190.5
        c=0 tag=oura anchor=2026-01-25 n=1 first=2026-01-17 last=2026-01-17 own=1 nils=0 sum=43.0
        c=0 tag=whoop anchor=2026-01-25 n=1 first=2026-01-19 last=2026-01-19 own=1 nils=0 sum=39.5
        c=1 tag=apple-health anchor=2025-08-12 n=5 first=2025-07-25 last=2025-08-05 own=5 nils=0 sum=316.5
        c=1 tag=oura anchor=2025-08-12 n=10 first=2025-07-23 last=2025-08-11 own=10 nils=0 sum=559.0
        c=1 tag=whoop anchor=2025-08-12 n=6 first=2025-07-27 last=2025-08-12 own=6 nils=0 sum=373.0
        c=2 tag=apple-health anchor=2025-04-15 n=5 first=2025-04-02 last=2025-04-10 own=2 nils=3 sum=138.5
        c=2 tag=oura anchor=2025-04-15 n=5 first=2025-03-31 last=2025-04-09 own=3 nils=2 sum=148.5
        c=2 tag=whoop anchor=2025-04-15 n=2 first=2025-03-30 last=2025-04-07 own=2 nils=0 sum=103.5
        c=4 tag=whoop anchor=2025-01-30 n=2 first=2025-01-29 last=2025-01-30 own=2 nils=0 sum=112.5
        c=5 tag=apple-health anchor=2025-01-19 n=1 first=2025-01-10 last=2025-01-10 own=1 nils=0 sum=59.5
        c=5 tag=oura anchor=2025-01-19 n=4 first=2025-01-11 last=2025-01-14 own=3 nils=1 sum=136.0
        c=5 tag=whoop anchor=2025-01-19 n=4 first=2025-01-15 last=2025-01-18 own=4 nils=0 sum=222.5
        c=6 tag=apple-health anchor=2025-07-31 n=7 first=2025-07-13 last=2025-07-31 own=5 nils=2 sum=283.5
        c=6 tag=oura anchor=2025-07-31 n=9 first=2025-07-11 last=2025-07-28 own=7 nils=2 sum=434.0
        c=6 tag=whoop anchor=2025-07-31 n=5 first=2025-07-22 last=2025-07-29 own=4 nils=1 sum=238.5
        c=7 tag=apple-health anchor=2025-06-18 n=1 first=2025-06-13 last=2025-06-13 own=1 nils=0 sum=56.0
        c=7 tag=oura anchor=2025-06-18 n=1 first=2025-06-14 last=2025-06-14 own=1 nils=0 sum=56.0
        c=7 tag=whoop anchor=2025-06-18 n=2 first=2025-06-15 last=2025-06-16 own=2 nils=0 sum=106.0
        c=9 tag=apple-health anchor=2025-05-28 n=5 first=2025-05-13 last=2025-05-21 own=4 nils=1 sum=173.5
        c=9 tag=oura anchor=2025-05-28 n=10 first=2025-05-09 last=2025-05-25 own=8 nils=2 sum=452.0
        c=9 tag=whoop anchor=2025-05-28 n=3 first=2025-05-08 last=2025-05-24 own=1 nils=2 sum=42.5
        c=10 tag=apple-health anchor=2025-04-30 n=4 first=2025-04-11 last=2025-04-22 own=4 nils=0 sum=193.0
        c=10 tag=oura anchor=2025-04-30 n=6 first=2025-04-14 last=2025-04-26 own=4 nils=2 sum=232.5
        c=10 tag=whoop anchor=2025-04-30 n=7 first=2025-04-10 last=2025-04-25 own=6 nils=1 sum=347.0
        c=11 tag=apple-health anchor=2025-11-09 n=2 first=2025-10-29 last=2025-11-04 own=1 nils=1 sum=73.0
        c=11 tag=oura anchor=2025-11-09 n=5 first=2025-11-01 last=2025-11-07 own=4 nils=1 sum=197.5
        c=11 tag=whoop anchor=2025-11-09 n=3 first=2025-10-30 last=2025-11-03 own=3 nils=0 sum=125.0
        c=12 tag=apple-health anchor=2026-01-21 n=4 first=2026-01-02 last=2026-01-14 own=2 nils=0 sum=214.5
        c=12 tag=oura anchor=2026-01-21 n=3 first=2026-01-08 last=2026-01-12 own=3 nils=0 sum=181.5
        c=12 tag=whoop anchor=2026-01-21 n=7 first=2026-01-01 last=2026-01-13 own=5 nils=2 sum=291.5
        c=13 tag=apple-health anchor=2025-02-14 n=6 first=2025-01-26 last=2025-02-06 own=4 nils=2 sum=202.5
        c=13 tag=oura anchor=2025-02-14 n=4 first=2025-01-30 last=2025-02-05 own=4 nils=0 sum=223.5
        c=13 tag=whoop anchor=2025-02-14 n=6 first=2025-01-25 last=2025-02-09 own=6 nils=0 sum=340.5
        c=14 tag=apple-health anchor=2025-12-24 n=7 first=2025-12-04 last=2025-12-16 own=5 nils=2 sum=231.5
        c=14 tag=oura anchor=2025-12-24 n=4 first=2025-12-06 last=2025-12-17 own=3 nils=1 sum=150.0
        c=14 tag=whoop anchor=2025-12-24 n=3 first=2025-12-08 last=2025-12-15 own=3 nils=0 sum=152.5
        c=15 tag=apple-health anchor=2025-03-08 n=6 first=2025-02-19 last=2025-03-01 own=5 nils=1 sum=295.0
        c=15 tag=oura anchor=2025-03-08 n=4 first=2025-02-22 last=2025-02-28 own=3 nils=1 sum=163.5
        c=15 tag=whoop anchor=2025-03-08 n=5 first=2025-02-16 last=2025-03-02 own=5 nils=0 sum=303.0
        c=16 tag=apple-health anchor=2025-10-29 n=8 first=2025-10-11 last=2025-10-28 own=8 nils=0 sum=414.0
        c=16 tag=oura anchor=2025-10-29 n=4 first=2025-10-12 last=2025-10-21 own=4 nils=0 sum=239.0
        c=16 tag=whoop anchor=2025-10-29 n=7 first=2025-10-10 last=2025-10-24 own=6 nils=1 sum=307.0
        c=17 tag=apple-health anchor=2026-01-22 n=4 first=2026-01-12 last=2026-01-16 own=4 nils=0 sum=245.5
        c=17 tag=oura anchor=2026-01-22 n=9 first=2026-01-02 last=2026-01-17 own=8 nils=1 sum=444.0
        c=17 tag=whoop anchor=2026-01-22 n=4 first=2026-01-06 last=2026-01-18 own=4 nils=0 sum=215.5
        c=18 tag=apple-health anchor=2025-04-25 n=4 first=2025-04-11 last=2025-04-16 own=2 nils=2 sum=93.5
        c=18 tag=oura anchor=2025-04-25 n=2 first=2025-04-12 last=2025-04-17 own=2 nils=0 sum=103.0
        c=18 tag=whoop anchor=2025-04-25 n=1 first=2025-04-15 last=2025-04-15 own=1 nils=0 sum=64.5
        c=19 tag=apple-health anchor=2025-10-23 n=4 first=2025-10-14 last=2025-10-20 own=3 nils=1 sum=149.0
        c=19 tag=oura anchor=2025-10-23 n=7 first=2025-10-08 last=2025-10-21 own=7 nils=0 sum=391.0
        c=19 tag=whoop anchor=2025-10-23 n=3 first=2025-10-09 last=2025-10-17 own=2 nils=1 sum=93.0
        c=20 tag=oura anchor=2025-04-07 n=1 first=2025-04-01 last=2025-04-01 own=1 nils=0 sum=38.0
        c=20 tag=whoop anchor=2025-04-07 n=3 first=2025-04-02 last=2025-04-04 own=2 nils=1 sum=90.0
        c=21 tag=apple-health anchor=2025-03-13 n=4 first=2025-02-23 last=2025-03-06 own=4 nils=0 sum=198.5
        c=21 tag=oura anchor=2025-03-13 n=5 first=2025-02-24 last=2025-03-03 own=4 nils=1 sum=177.5
        c=21 tag=whoop anchor=2025-03-13 n=5 first=2025-02-21 last=2025-03-05 own=4 nils=1 sum=189.5
        c=22 tag=apple-health anchor=2025-10-29 n=7 first=2025-10-15 last=2025-10-24 own=6 nils=1 sum=311.0
        c=22 tag=oura anchor=2025-10-29 n=4 first=2025-10-12 last=2025-10-22 own=4 nils=0 sum=210.5
        c=22 tag=whoop anchor=2025-10-29 n=2 first=2025-10-14 last=2025-10-18 own=2 nils=0 sum=132.5
        c=23 tag=apple-health anchor=2025-09-19 n=4 first=2025-08-31 last=2025-09-18 own=3 nils=1 sum=159.5
        c=23 tag=oura anchor=2025-09-19 n=10 first=2025-09-01 last=2025-09-16 own=9 nils=1 sum=536.5
        c=23 tag=whoop anchor=2025-09-19 n=6 first=2025-09-03 last=2025-09-19 own=5 nils=1 sum=289.5
        c=24 tag=apple-health anchor=2025-11-29 n=4 first=2025-11-11 last=2025-11-20 own=4 nils=0 sum=224.0
        c=24 tag=oura anchor=2025-11-29 n=4 first=2025-11-09 last=2025-11-18 own=4 nils=0 sum=202.5
        c=24 tag=whoop anchor=2025-11-29 n=4 first=2025-11-12 last=2025-11-19 own=3 nils=1 sum=181.0
        c=25 tag=apple-health anchor=2025-03-23 n=7 first=2025-03-04 last=2025-03-16 own=5 nils=2 sum=252.0
        c=25 tag=oura anchor=2025-03-23 n=4 first=2025-03-03 last=2025-03-14 own=3 nils=1 sum=152.5
        c=25 tag=whoop anchor=2025-03-23 n=3 first=2025-03-05 last=2025-03-15 own=3 nils=0 sum=181.5
        c=26 tag=apple-health anchor=2025-11-20 n=3 first=2025-11-02 last=2025-11-08 own=3 nils=0 sum=178.5
        c=26 tag=oura anchor=2025-11-20 n=9 first=2025-11-04 last=2025-11-16 own=8 nils=1 sum=442.5
        c=26 tag=whoop anchor=2025-11-20 n=5 first=2025-11-05 last=2025-11-18 own=5 nils=0 sum=206.0
        c=27 tag=apple-health anchor=2025-11-25 n=3 first=2025-11-15 last=2025-11-25 own=3 nils=0 sum=170.5
        c=27 tag=oura anchor=2025-11-25 n=4 first=2025-11-19 last=2025-11-24 own=3 nils=1 sum=176.0
        c=27 tag=whoop anchor=2025-11-25 n=4 first=2025-11-16 last=2025-11-22 own=3 nils=1 sum=136.5
        c=28 tag=apple-health anchor=2025-11-11 n=3 first=2025-10-31 last=2025-11-03 own=3 nils=0 sum=138.5
        c=28 tag=whoop anchor=2025-11-11 n=3 first=2025-10-29 last=2025-11-01 own=2 nils=1 sum=141.5
        c=29 tag=apple-health anchor=2025-06-24 n=3 first=2025-06-06 last=2025-06-09 own=0 nils=2 sum=54.0
        c=29 tag=oura anchor=2025-06-24 n=7 first=2025-06-04 last=2025-06-15 own=0 nils=0 sum=336.0
        c=29 tag=whoop anchor=2025-06-24 n=3 first=2025-06-05 last=2025-06-16 own=0 nils=0 sum=159.5
        c=30 tag=apple-health anchor=2025-02-07 n=5 first=2025-01-23 last=2025-02-02 own=3 nils=2 sum=135.5
        c=30 tag=oura anchor=2025-02-07 n=5 first=2025-01-18 last=2025-02-03 own=5 nils=0 sum=206.0
        c=30 tag=whoop anchor=2025-02-07 n=7 first=2025-01-19 last=2025-01-31 own=6 nils=1 sum=316.5
        c=31 tag=apple-health anchor=2025-11-06 n=2 first=2025-11-02 last=2025-11-03 own=2 nils=0 sum=121.5
        c=31 tag=whoop anchor=2025-11-06 n=2 first=2025-11-04 last=2025-11-05 own=2 nils=0 sum=126.0
        c=32 tag=apple-health anchor=2025-06-08 n=8 first=2025-05-19 last=2025-06-04 own=8 nils=0 sum=448.0
        c=32 tag=oura anchor=2025-06-08 n=6 first=2025-05-20 last=2025-06-05 own=6 nils=0 sum=306.5
        c=32 tag=whoop anchor=2025-06-08 n=4 first=2025-05-26 last=2025-06-03 own=4 nils=0 sum=228.0
        c=33 tag=apple-health anchor=2025-10-21 n=5 first=2025-10-01 last=2025-10-09 own=4 nils=1 sum=217.0
        c=33 tag=oura anchor=2025-10-21 n=3 first=2025-10-05 last=2025-10-11 own=2 nils=1 sum=90.0
        c=33 tag=whoop anchor=2025-10-21 n=5 first=2025-10-04 last=2025-10-13 own=5 nils=0 sum=268.5
        c=34 tag=apple-health anchor=2025-12-09 n=7 first=2025-11-19 last=2025-12-03 own=6 nils=1 sum=336.0
        c=34 tag=oura anchor=2025-12-09 n=5 first=2025-11-24 last=2025-11-29 own=5 nils=0 sum=260.0
        c=34 tag=whoop anchor=2025-12-09 n=3 first=2025-11-23 last=2025-12-02 own=3 nils=0 sum=131.5
        c=35 tag=apple-health anchor=2025-09-13 n=6 first=2025-08-24 last=2025-09-04 own=6 nils=0 sum=338.5
        c=35 tag=oura anchor=2025-09-13 n=3 first=2025-08-25 last=2025-09-03 own=1 nils=2 sum=39.0
        c=35 tag=whoop anchor=2025-09-13 n=3 first=2025-08-27 last=2025-08-31 own=2 nils=1 sum=117.0
        c=36 tag=apple-health anchor=2025-06-24 n=8 first=2025-06-06 last=2025-06-20 own=8 nils=0 sum=417.5
        c=36 tag=oura anchor=2025-06-24 n=6 first=2025-06-04 last=2025-06-23 own=4 nils=2 sum=209.5
        c=36 tag=whoop anchor=2025-06-24 n=7 first=2025-06-08 last=2025-06-24 own=4 nils=3 sum=183.5
        c=37 tag=apple-health anchor=2025-11-29 n=3 first=2025-11-16 last=2025-11-20 own=3 nils=0 sum=167.5
        c=37 tag=oura anchor=2025-11-29 n=3 first=2025-11-14 last=2025-11-17 own=3 nils=0 sum=189.5
        c=37 tag=whoop anchor=2025-11-29 n=6 first=2025-11-10 last=2025-11-21 own=6 nils=0 sum=272.0
        c=38 tag=apple-health anchor=2025-09-12 n=9 first=2025-08-23 last=2025-09-07 own=7 nils=2 sum=363.5
        c=38 tag=oura anchor=2025-09-12 n=4 first=2025-08-24 last=2025-09-09 own=4 nils=0 sum=231.5
        c=38 tag=whoop anchor=2025-09-12 n=5 first=2025-08-26 last=2025-09-04 own=4 nils=1 sum=207.5
        c=39 tag=apple-health anchor=2025-05-24 n=1 first=2025-05-20 last=2025-05-20 own=1 nils=0 sum=46.5
        c=39 tag=oura anchor=2025-05-24 n=2 first=2025-05-18 last=2025-05-19 own=2 nils=0 sum=111.5
    """.trimIndent()
}
