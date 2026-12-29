package com.mova.analytics

import com.mova.analytics.GoalMeasure.DatedSample
import com.mova.analytics.GoalMilestones.Sample
import com.mova.analytics.WeightSeries.DayValue
import com.mova.analytics.WeightSeries.ManualWeighIn
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneOffset
import java.time.ZonedDateTime
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Pins the weight-series pure twins (`WeightSeries`, `WeightTrendSummary`, `GoalMeasure`,
 * `GoalMilestones`) against the Swift `StrandAnalytics` twins BY ORACLE: the expected lines below
 * are the verbatim stdout of `Tools/WeightOracle` (`cd Tools/WeightOracle && swift run`) run
 * against the same fixture spread. Regenerate the literal from the Swift side; never edit it to
 * make this pass. Spec 031 AC-02.
 */
class WeightSeriesSwiftOracleTest {

    private val zone = ZoneOffset.UTC

    private fun at(y: Int, mo: Int, d: Int, h: Int = 12, mi: Int = 0): Instant =
        ZonedDateTime.of(y, mo, d, h, mi, 0, 0, zone).toInstant()

    private fun epoch(d: Instant): String = String.format(Locale.US, "%.0f", d.epochSecond.toDouble())
    private fun f(v: Double): String = String.format(Locale.US, "%.6f", v)
    private fun f(v: Double?): String = v?.let { String.format(Locale.US, "%.6f", it) } ?: "nil"

    private fun dayKey(d: Instant): String =
        LocalDate.ofInstant(d, zone).toString()

    // MARK: - merge / mergeEntries

    private val importedDays = listOf(
        DayValue("2026-12-01", 82.40), DayValue("2026-12-02", 82.10), DayValue("2026-12-03", 81.95),
        DayValue("2026-12-05", 81.70), DayValue("2026-12-06", 81.60),
    )
    private val manualDays = listOf(
        DayValue("2026-12-02", 82.55), DayValue("2026-12-05", 81.20), DayValue("2026-12-07", 81.05),
    )

    private fun describeMerge(): String =
        WeightSeries.merge(manualDays, importedDays).joinToString(",") {
            val src = if (it.source == WeightSeries.WeightSource.MANUAL) "manual" else "appleHealth"
            "${it.day}:${f(it.value)}:$src"
        }

    private fun describeMergeEntries(): String {
        val manualRows = listOf(
            ManualWeighIn("m-a", "2026-12-02", 82.55, at(2026, 12, 2, 7, 30), null, null),
            ManualWeighIn("m-b", "2026-12-02", 83.10, at(2026, 12, 2, 21, 10), "evening", null),
            ManualWeighIn("m-c", "2026-12-05", 81.20, at(2026, 12, 5, 6, 55), null, "saltyOrParty"),
        )
        return WeightSeries.mergeEntries(manualRows, importedDays).joinToString(",") { e ->
            val src = if (e.source == WeightSeries.WeightSource.MANUAL) "manual" else "appleHealth"
            "${e.day}:${f(e.value)}:$src:${e.id}:${e.takenAt?.let { epoch(it) } ?: "nil"}:${e.note ?: "nil"}:${e.waterMark ?: "nil"}:${e.isEditable}"
        }
    }

    @Test
    fun mergeMatchesSwiftOracleOutput() {
        assertEquals(
            "2026-12-01:82.400000:appleHealth,2026-12-02:82.550000:manual," +
                "2026-12-03:81.950000:appleHealth,2026-12-05:81.200000:manual," +
                "2026-12-06:81.600000:appleHealth,2026-12-07:81.050000:manual",
            describeMerge(),
        )
        assertEquals(
            "2026-12-06:81.600000:appleHealth:imported-2026-12-06:nil:nil:nil:false," +
                "2026-12-05:81.200000:manual:m-c:1796453700:nil:saltyOrParty:true," +
                "2026-12-03:81.950000:appleHealth:imported-2026-12-03:nil:nil:nil:false," +
                "2026-12-02:83.100000:manual:m-b:1796245800:evening:nil:true," +
                "2026-12-02:82.550000:manual:m-a:1796196600:nil:nil:true," +
                "2026-12-01:82.400000:appleHealth:imported-2026-12-01:nil:nil:nil:false",
            describeMergeEntries(),
        )
    }

    // MARK: - GoalMeasure folds

    private val gappy = listOf(
        DatedSample(at(2026, 10, 1).epochSecond.toDouble(), 85.0),
        DatedSample(at(2026, 10, 8).epochSecond.toDouble(), 84.6),
        DatedSample(at(2026, 10, 22).epochSecond.toDouble(), 83.9),
        DatedSample(at(2026, 11, 3).epochSecond.toDouble(), 83.4),
        DatedSample(at(2026, 11, 4).epochSecond.toDouble(), 84.1),
        DatedSample(at(2026, 12, 1).epochSecond.toDouble(), 82.0),
    )

    @Test
    fun foldsMatchSwiftOracleOutput() {
        assertEquals(
            "80.000000,80.000000,80.000000,80.000000",
            GoalMeasure.smoothedSeries(listOf(80.0, 80.0, 80.0, 80.0), GoalMeasure.WEIGHT_TREND)
                .joinToString(",") { f(it) },
        )
        assertEquals(
            "85.000000,84.846229,84.258554,83.773707,83.795558,82.276324",
            GoalMeasure.smoothedSeriesDated(gappy, GoalMeasure.WEIGHT_TREND)
                .joinToString(",") { f(it) },
        )
        assertEquals(
            "80.000000,79.986607",
            GoalMeasure.smoothedSeries(
                listOf(80.0, 0.0, 500.0, 79.8, Double.POSITIVE_INFINITY), GoalMeasure.WEIGHT_TREND,
            ).joinToString(",") { f(it) },
        )
    }

    // MARK: - observedRatePerDay

    private val rateNow = at(2026, 12, 20).epochSecond.toDouble()

    @Test
    fun rateMatchesSwiftOracleOutput() {
        val fitted = (0 until 20).map { i ->
            Sample(at(2026, 12, 1).plusSeconds(i * 86_400L).epochSecond.toDouble(), 82.0 - 0.12 * i)
        }
        assertEquals("-0.120000", f(GoalMilestones.observedRatePerDay(fitted, rateNow)))
        assertEquals("nil", f(GoalMilestones.observedRatePerDay(
            listOf(Sample(at(2026, 12, 1).epochSecond.toDouble(), 80.0),
                   Sample(at(2026, 12, 10).epochSecond.toDouble(), 79.5)), rateNow)))
        assertEquals("nil", f(GoalMilestones.observedRatePerDay(
            (0 until 10).map { i ->
                Sample(at(2026, 12, 19).plusSeconds(i * 86_400L).epochSecond.toDouble(), 80.0)
            }, rateNow)))
    }

    // MARK: - summarize / smoothedSeries / displayWeight

    private val weighIns: List<DatedSample> = run {
        val list = (0 until 35).map { i ->
            val d = at(2026, 11, 15).plusSeconds(i * 86_400L)
            DatedSample(d.epochSecond.toDouble(), 82.0 - 0.14 * i + 0.6 * kotlin.math.sin(i * 1.7))
        }.toMutableList()
        list += DatedSample(at(2026, 12, 5).epochSecond.toDouble(), 120.0)
        list += DatedSample(at(2026, 12, 6).epochSecond.toDouble(), 0.0)
        list
    }

    private fun describe(s: WeightTrendSummary?): String =
        s?.let {
            "latest=${f(it.latestKg)}@${epoch(Instant.ofEpochSecond(it.latestAt.toLong()))}," +
                "trend=${f(it.trendKg)},reliable=${it.isTrendReliable}," +
                "d7=${f(it.change7dKg)},d30=${f(it.change30dKg)}," +
                "rateWk=${f(it.ratePerWeekKg)},n=${it.readingCount}"
        } ?: "nil"

    @Test
    fun summarizeMatchesSwiftOracleOutput() {
        val now = at(2026, 12, 20).epochSecond.toDouble()
        val full = WeightTrendSummary.summarize(weighIns, now)
        assertEquals(
            "latest=77.809642@1797681600,trend=80.019610,reliable=true," +
                "d7=-1.251124,d30=-1.891783,rateWk=-0.220564,n=36",
            describe(full),
        )
        val sparse = WeightTrendSummary.summarize(
            listOf(DatedSample(at(2026, 12, 18).epochSecond.toDouble(), 80.0),
                   DatedSample(at(2026, 12, 19).epochSecond.toDouble(), 80.2),
                   DatedSample(at(2026, 12, 20).epochSecond.toDouble(), 80.1)),
            now,
        )
        assertEquals(
            "latest=80.100000@1797768000,trend=80.019193,reliable=false," +
                "d7=nil,d30=nil,rateWk=nil,n=3",
            describe(sparse),
        )
        assertEquals("nil", describe(WeightTrendSummary.summarize(emptyList(), now)))
        assertEquals("nil", describe(WeightTrendSummary.summarize(
            listOf(DatedSample(now, 0.0), DatedSample(now, 600.0)), now)))

        assertEquals(
            "2026-11-15:82.000000,2026-11-16:82.030470,2026-11-17:81.999411," +
                "2026-11-18:81.934125,2026-11-19:81.920888,2026-11-20:81.911393," +
                "2026-11-21:81.832953,2026-11-22:81.753675,2026-11-23:81.729689," +
                "2026-11-24:81.679354,2026-11-25:81.568443,2026-11-26:81.488227," +
                "2026-11-27:81.450167,2026-11-28:81.360742,2026-11-29:81.233249," +
                "2026-11-30:81.158392,2026-12-01:81.100076,2026-12-02:80.977428," +
                "2026-12-03:80.847884,2026-12-04:80.777978,2026-12-05:80.693565," +
                "2026-12-05:83.325799,2026-12-06:83.003581,2026-12-07:82.718275," +
                "2026-12-08:82.494143,2026-12-09:82.237677,2026-12-10:81.947353," +
                "2026-12-11:81.715797,2026-12-12:81.519481,2026-12-13:81.270733," +
                "2026-12-14:81.014643,2026-12-15:80.826298,2026-12-16:80.640362," +
                "2026-12-17:80.397745,2026-12-18:80.178227,2026-12-19:80.019610",
            WeightTrendSummary.smoothedSeries(weighIns)
                .joinToString(",") { "${dayKey(Instant.ofEpochSecond(it.date.toLong()))}:${f(it.value)}" },
        )
    }

    @Test
    fun displayTiersMatchSwiftOracleOutput() {
        val now = at(2026, 12, 20).epochSecond.toDouble()
        val full = WeightTrendSummary.summarize(weighIns, now)
        val sparse = WeightTrendSummary.summarize(
            listOf(DatedSample(at(2026, 12, 18).epochSecond.toDouble(), 80.0),
                   DatedSample(at(2026, 12, 19).epochSecond.toDouble(), 80.2),
                   DatedSample(at(2026, 12, 20).epochSecond.toDouble(), 80.1)),
            now,
        )
        fun d(r: WeightSeries.DisplayWeight) = "${f(r.kg)}:${r.tier.name.lowercase()}"

        assertEquals("80.019610:trend", d(WeightSeries.displayWeight(full, 84.0)))
        assertEquals("80.100000:measured", d(WeightSeries.displayWeight(sparse, 84.0)))
        assertEquals("84.000000:profile", d(WeightSeries.displayWeight(null, 84.0)))
    }

    @Test
    fun dayAnchorMatchesSwiftOracleOutput() {
        assertEquals("1796990400",
                     WeightSeries.dateForDay("2026-12-11", zone)?.let { epoch(it) })
        assertEquals("nil", WeightSeries.dateForDay("2026-13-40", zone)?.let { epoch(it) } ?: "nil")
    }
}
