package com.mova.analytics

import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.ZoneId

/**
 * Spec 044 / AC-02: `planOccurrences` output must be byte-identical to the Swift twin's.
 * The expected block is the stdout of `Tools/MedScheduleOracle` (the Swift planner run
 * standalone) pasted verbatim — never edit it to make this pass; regenerate it with
 * `swift run` in `Tools/MedScheduleOracle` instead. The mirror literals in
 * `MedicationScheduleTests.swift` guard the other direction.
 */
class MedicationScheduleTest {

    private data class Fixture(
        val label: String,
        val timesJson: String,
        val weekdaysJson: String,
        val startDay: String,
        val endDay: String?,
        val zone: String,
        val from: Long,
        val horizon: Int,
    )

    private fun render(f: Fixture): String {
        val occ = MedicationSchedule.planOccurrences(
            timesJson = f.timesJson,
            weekdaysJson = f.weekdaysJson,
            startDay = f.startDay,
            endDay = f.endDay,
            from = f.from,
            horizonDays = f.horizon,
            zone = ZoneId.of(f.zone),
        ).joinToString(",")
        return "${f.label}|times=${f.timesJson}|wd=${f.weekdaysJson}|start=${f.startDay}" +
            "|end=${f.endDay ?: "-"}|zone=${f.zone}|from=${f.from}|horizon=${f.horizon}" +
            "|occurrences=$occ"
    }

    private val fixtures = listOf(
        Fixture("everyday-two-times", "[\"08:00\",\"20:00\"]", "[]",
            "2025-01-06", null, "UTC", 1736078400L, 3),
        Fixture("weekday-mwf", "[\"07:30\"]", "[1,3,5]",
            "2025-01-06", null, "UTC", 1736121600L, 8),
        Fixture("from-midday", "[\"08:00\",\"20:00\"]", "[]",
            "2025-01-06", null, "UTC", 1736164800L, 2),
        Fixture("dst-spring-ny", "[\"08:00\",\"20:00\"]", "[]",
            "2025-03-01", null, "America/New_York", 1741453200L, 3),
        Fixture("dst-fall-ny", "[\"08:00\"]", "[]",
            "2025-10-25", null, "America/New_York", 1762012800L, 3),
        Fixture("bounded-plan", "[\"09:00\"]", "[]",
            "2025-01-10", "2025-01-12", "UTC", 1736121600L, 10),
        Fixture("starts-tomorrow", "[\"09:00\"]", "[]",
            "2025-01-08", null, "UTC", 1736121600L, 3),
        Fixture("ended-plan", "[\"09:00\"]", "[]",
            "2024-12-01", "2025-01-05", "UTC", 1736121600L, 3),
        Fixture("malformed-times", "not json", "[]",
            "2025-01-06", null, "UTC", 1736121600L, 2),
        Fixture("bad-times-filtered", "[\"08:00\",\"8:00\",\"25:00\",\"12:60\",\" 09:00\"]", "[]",
            "2025-01-06", null, "UTC", 1736121600L, 2),
        Fixture("weekday-garbage", "[\"09:00\"]", "[true,1,9,-2]",
            "2025-01-06", null, "UTC", 1736121600L, 8),
        Fixture("sunday-only", "[\"10:00\"]", "[7]",
            "2025-01-06", null, "UTC", 1736121600L, 10),
        Fixture("year-boundary", "[\"09:00\"]", "[]",
            "2024-12-30", null, "UTC", 1735560000L, 4),
        Fixture("leap-day", "[\"09:00\"]", "[]",
            "2024-02-28", null, "UTC", 1709121600L, 3),
        Fixture("minute-edge", "[\"00:00\",\"23:59\"]", "[]",
            "2025-01-06", null, "UTC", 1736121600L, 2),
        Fixture("tokyo-weekends", "[\"21:00\"]", "[6,7]",
            "2025-01-06", null, "Asia/Tokyo", 1736089200L, 9),
    )

    // Verbatim stdout of `swift run` in Tools/MedScheduleOracle — do not edit by hand.
    private val expected = """
everyday-two-times|times=["08:00","20:00"]|wd=[]|start=2025-01-06|end=-|zone=UTC|from=1736078400|horizon=3|occurrences=1736150400,1736193600,1736236800,1736280000
weekday-mwf|times=["07:30"]|wd=[1,3,5]|start=2025-01-06|end=-|zone=UTC|from=1736121600|horizon=8|occurrences=1736148600,1736321400,1736494200,1736753400
from-midday|times=["08:00","20:00"]|wd=[]|start=2025-01-06|end=-|zone=UTC|from=1736164800|horizon=2|occurrences=1736193600,1736236800,1736280000
dst-spring-ny|times=["08:00","20:00"]|wd=[]|start=2025-03-01|end=-|zone=America/New_York|from=1741453200|horizon=3|occurrences=1741482000,1741521600,1741564800,1741608000,1741651200
dst-fall-ny|times=["08:00"]|wd=[]|start=2025-10-25|end=-|zone=America/New_York|from=1762012800|horizon=3|occurrences=1762088400,1762174800
bounded-plan|times=["09:00"]|wd=[]|start=2025-01-10|end=2025-01-12|zone=UTC|from=1736121600|horizon=10|occurrences=1736499600,1736586000,1736672400
starts-tomorrow|times=["09:00"]|wd=[]|start=2025-01-08|end=-|zone=UTC|from=1736121600|horizon=3|occurrences=1736326800
ended-plan|times=["09:00"]|wd=[]|start=2024-12-01|end=2025-01-05|zone=UTC|from=1736121600|horizon=3|occurrences=
malformed-times|times=not json|wd=[]|start=2025-01-06|end=-|zone=UTC|from=1736121600|horizon=2|occurrences=
bad-times-filtered|times=["08:00","8:00","25:00","12:60"," 09:00"]|wd=[]|start=2025-01-06|end=-|zone=UTC|from=1736121600|horizon=2|occurrences=1736150400,1736236800
weekday-garbage|times=["09:00"]|wd=[true,1,9,-2]|start=2025-01-06|end=-|zone=UTC|from=1736121600|horizon=8|occurrences=1736154000,1736758800
sunday-only|times=["10:00"]|wd=[7]|start=2025-01-06|end=-|zone=UTC|from=1736121600|horizon=10|occurrences=1736676000
year-boundary|times=["09:00"]|wd=[]|start=2024-12-30|end=-|zone=UTC|from=1735560000|horizon=4|occurrences=1735635600,1735722000,1735808400
leap-day|times=["09:00"]|wd=[]|start=2024-02-28|end=-|zone=UTC|from=1709121600|horizon=3|occurrences=1709197200,1709283600
minute-edge|times=["00:00","23:59"]|wd=[]|start=2025-01-06|end=-|zone=UTC|from=1736121600|horizon=2|occurrences=1736207940,1736208000,1736294340
tokyo-weekends|times=["21:00"]|wd=[6,7]|start=2025-01-06|end=-|zone=Asia/Tokyo|from=1736089200|horizon=9|occurrences=1736596800,1736683200
    """.trimIndent()

    @Test
    fun oracle_fixture_matrix_is_byte_identical() {
        val actual = fixtures.joinToString("\n") { render(it) }
        assertEquals(expected, actual)
    }

    // Spec-pinned helpers: the HH:MM validator and the ISO weekday mapping.

    @Test
    fun parseHHMM_accepts_strict_shape_only() {
        assertEquals(MedicationSchedule.PlanTime(8, 0), MedicationSchedule.parseHHMM("08:00"))
        assertEquals(MedicationSchedule.PlanTime(0, 0), MedicationSchedule.parseHHMM("00:00"))
        assertEquals(MedicationSchedule.PlanTime(23, 59), MedicationSchedule.parseHHMM("23:59"))
        for (bad in listOf("8:00", " 08:00", "24:00", "12:60", "08:0", "0800", "8:0a", "")) {
            assertEquals(null, MedicationSchedule.parseHHMM(bad))
        }
    }

    @Test
    fun isoWeekday_maps_calendar_to_iso() {
        // Calendar-style 1=Sun..7=Sat → ISO 1=Mon..7=Sun
        assertEquals(7, MedicationSchedule.isoWeekday(1))
        assertEquals(1, MedicationSchedule.isoWeekday(2))
        assertEquals(6, MedicationSchedule.isoWeekday(7))
    }
}
