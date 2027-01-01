package com.mova.ingest

import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.ZoneId
import java.util.Locale

/**
 * Pins the spec-042 lifting-importer additions (Strong CSV + FitNotes CSV, format detection and
 * the Strong weight-unit assumption) against the Swift `StrandImport` twin BY ORACLE: the
 * expected block below is the verbatim stdout of `Tools/LiftingOracle`
 * (`cd Tools/LiftingOracle && swift run`) run over the same fixtures. Regenerate the literal
 * from the Swift side; never edit it to make this pass.
 */
class LiftingSwiftOracleTest {

    private val berlin: ZoneId = ZoneId.of("Europe/Berlin")

    private fun fmt(s: LiftingImporter.Session): String {
        val top = s.topSetKg?.let { String.format(Locale.US, "%.4f", it) } ?: "nil"
        return "start=${s.startTs}|end=${s.endTs}" +
            "|vol=${String.format(Locale.US, "%.4f", s.volumeLoadKg)}|sets=${s.setCount}" +
            "|ex=${s.exerciseCount}|reps=${s.totalReps}|top=$top|title=${s.title ?: "nil"}"
    }

    private fun fmtLabel(f: LiftingImporter.Format): String = when (f) {
        LiftingImporter.Format.HEVY_CSV -> "hevyCsv"
        LiftingImporter.Format.LIFTOSAUR_JSON -> "liftosaurJson"
        LiftingImporter.Format.STRONG_CSV -> "strongCsv"
        LiftingImporter.Format.FITNOTES_CSV -> "fitnotesCsv"
    }

    private fun dump(label: String, r: LiftingImporter.Result): String {
        val sb = StringBuilder()
        sb.append("$label.count=${r.sessions.size}\n")
        sb.append("$label.skipped=${r.skipped}\n")
        sb.append("$label.assumed=${r.strongAssumedUnit?.name?.lowercase() ?: "nil"}\n")
        r.sessions.forEachIndexed { i, s -> sb.append("$label[$i]=${fmt(s)}\n") }
        return sb.toString()
    }

    // --- Fixture: Strong CSV, bare `Weight` column (kg assumed) --------------------
    private val strongKg = """
Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE
2026-01-05 18:30:00,Push Day,0:45:00,Bench Press,1,60,10,0,0,,,8
2026-01-05 18:30:00,Push Day,0:45:00,Bench Press,2,60,8,0,0,,,8
2026-01-05 18:30:00,Push Day,0:45:00,Incline Press,1,40,12,0,0,,,
2026-01-05 18:30:00,Push Day,0:45:00,Run,1,,0,500,60,,,
2026-01-07 09:00:00,Pull Day,30:00,Row,1,50,10,0,0,,,
""".trimIndent().toByteArray()

    // --- Fixture: Strong CSV, unit-bearing `Weight (lb)` header (param ignored) ----
    private val strongLbHeader = """
Date,Workout Name,Duration,Exercise Name,Set Order,Weight (lb),Reps
2026-01-05 18:30:00,Push Day,0:45:00,Bench Press,1,100,10
""".trimIndent().toByteArray()

    // --- Fixture: FitNotes, `Weight (kg)` column ----------------------------------
    private val fitnotesKg = """
Date,Exercise,Category,Weight (kg),Reps,Distance,Distance Unit,Time
05/01/2026,Squat,Legs,100,5,0,,00:30
05/01/2026,Squat,Legs,100,5,0,,00:30
05/01/2026,Bench Press,Chest,80,8,0,,
07/01/2026,Row,Back,60,10,0,,
""".trimIndent().toByteArray()

    // --- Fixture: FitNotes, `Weight (lbs)` column ---------------------------------
    private val fitnotesLb = """
Date,Exercise,Category,Weight (lbs),Reps
05/01/2026,Squat,Legs,200,5
""".trimIndent().toByteArray()

    // --- Fixture: malformed spread --------------------------------------------------
    private val malformed = """
Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps
not-a-date,Bad,0:10:00,Bench,1,60,10
2026-01-05 18:30:00,Bad,0:10:00,Bench,2,60,zzz
2026-01-05 18:30:00,Bad,0:10:00,Bench,3,1e9999,10
2026-01-05 18:30:00,Good,0:10:00,Bench,4,60,10
""".trimIndent().toByteArray()

    private fun actual(): String {
        val sb = StringBuilder()
        sb.append("detect.strongKg=${fmtLabel(LiftingImporter.detectFormat(strongKg))}\n")
        sb.append("detect.strongLbHeader=${fmtLabel(LiftingImporter.detectFormat(strongLbHeader))}\n")
        sb.append("detect.fitnotesKg=${fmtLabel(LiftingImporter.detectFormat(fitnotesKg))}\n")
        sb.append("detect.fitnotesLb=${fmtLabel(LiftingImporter.detectFormat(fitnotesLb))}\n")
        sb.append("detect.malformed=${fmtLabel(LiftingImporter.detectFormat(malformed))}\n")
        sb.append("strongNeedsUnit.strongKg=${LiftingImporter.strongNeedsUnitChoice(strongKg)}\n")
        sb.append("strongNeedsUnit.strongLbHeader=${LiftingImporter.strongNeedsUnitChoice(strongLbHeader)}\n")
        sb.append("strongNeedsUnit.fitnotesKg=${LiftingImporter.strongNeedsUnitChoice(fitnotesKg)}\n")

        sb.append(dump("strong.kgAssumed",
            LiftingImporter.parse(strongKg, berlin, LiftingImporter.StrongWeightUnit.KG)))
        sb.append(dump("strong.lbAssumed",
            LiftingImporter.parse(strongKg, berlin, LiftingImporter.StrongWeightUnit.LB)))
        sb.append(dump("strong.lbHeader",
            LiftingImporter.parse(strongLbHeader, berlin, LiftingImporter.StrongWeightUnit.KG)))
        sb.append(dump("fitnotes.kg", LiftingImporter.parse(fitnotesKg, berlin)))
        sb.append(dump("fitnotes.lb", LiftingImporter.parse(fitnotesLb, berlin)))
        sb.append(dump("malformed",
            LiftingImporter.parse(malformed, berlin, LiftingImporter.StrongWeightUnit.KG)))

        fun dur(s: String) = LiftingImporter.parseStrongDuration(s)?.toDouble() ?: -1.0
        sb.append("duration.a=${dur("0:45:00")}\n")
        sb.append("duration.b=${dur("30:00")}\n")
        sb.append("duration.bad=${dur("abc")}\n")
        sb.append("noon=%.1f\n".format(LiftingImporter.fitnotesNoon("05/01/2026", berlin)?.toDouble() ?: -1.0))
        return sb.toString()
    }

    // Verbatim stdout of `cd Tools/LiftingOracle && swift run` — regenerate there, never hand-edit.
    private val expected = """
detect.strongKg=strongCsv
detect.strongLbHeader=strongCsv
detect.fitnotesKg=fitnotesCsv
detect.fitnotesLb=fitnotesCsv
detect.malformed=strongCsv
strongNeedsUnit.strongKg=true
strongNeedsUnit.strongLbHeader=false
strongNeedsUnit.fitnotesKg=false
strong.kgAssumed.count=2
strong.kgAssumed.skipped=1
strong.kgAssumed.assumed=kg
strong.kgAssumed[0]=start=1767634200|end=1767636900|vol=1560.0000|sets=3|ex=2|reps=30|top=60.0000|title=Push Day
strong.kgAssumed[1]=start=1767772800|end=1767774600|vol=500.0000|sets=1|ex=1|reps=10|top=50.0000|title=Pull Day
strong.lbAssumed.count=2
strong.lbAssumed.skipped=1
strong.lbAssumed.assumed=lb
strong.lbAssumed[0]=start=1767634200|end=1767636900|vol=707.6041|sets=3|ex=2|reps=30|top=27.2155|title=Push Day
strong.lbAssumed[1]=start=1767772800|end=1767774600|vol=226.7962|sets=1|ex=1|reps=10|top=22.6796|title=Pull Day
strong.lbHeader.count=1
strong.lbHeader.skipped=0
strong.lbHeader.assumed=nil
strong.lbHeader[0]=start=1767634200|end=1767636900|vol=453.5924|sets=1|ex=1|reps=10|top=45.3592|title=Push Day
fitnotes.kg.count=2
fitnotes.kg.skipped=0
fitnotes.kg.assumed=nil
fitnotes.kg[0]=start=1767610800|end=1767610800|vol=1640.0000|sets=3|ex=2|reps=18|top=100.0000|title=nil
fitnotes.kg[1]=start=1767783600|end=1767783600|vol=600.0000|sets=1|ex=1|reps=10|top=60.0000|title=nil
fitnotes.lb.count=1
fitnotes.lb.skipped=0
fitnotes.lb.assumed=nil
fitnotes.lb[0]=start=1767610800|end=1767610800|vol=453.5924|sets=1|ex=1|reps=5|top=90.7185|title=nil
malformed.count=2
malformed.skipped=2
malformed.assumed=kg
malformed[0]=start=1767634200|end=1767634800|vol=0.0000|sets=1|ex=1|reps=10|top=nil|title=Bad
malformed[1]=start=1767634200|end=1767634800|vol=600.0000|sets=1|ex=1|reps=10|top=60.0000|title=Good
duration.a=2700.0
duration.b=1800.0
duration.bad=-1.0
noon=1767610800.0

""".trimIndent()

    @Test
    fun strongAndFitnotesLanesMatchSwiftOracleOutput() {
        assertEquals(expected, actual())
    }
}
