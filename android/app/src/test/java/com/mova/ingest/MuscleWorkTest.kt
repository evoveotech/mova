package com.mova.ingest

import com.mova.analytics.LiftMetrics
import com.mova.data.LiftMuscle
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Pins [MuscleWork] — the Muscles screen's attribution + rollup — against the Swift source of
 * truth by ORACLE.
 *
 * The expected block is the verbatim stdout of `Packages/StrandImport/Sources/StrandImport/
 * MuscleWork.swift` compiled standalone next to its real dependencies (`swiftc -O LiftMuscle.swift
 * MuscleGroups.swift MuscleWork.swift stubs.swift main.swift -o oracle && ./oracle`), run over a
 * fixed battery: stored-primary wins, secondary-only degenerate state, name inference through
 * `MuscleGroup.liftMuscles`, unattributable names, warmup/zero-rep filtering, RPE coverage, and
 * per-muscle best estimated 1RM.
 *
 * This rollup is what the whole Muscle-map feature reads. A divergence between the two
 * implementations here would mean the same log paints a different body on the other platform —
 * invisible in review, obvious on the screen.
 *
 * The mirror test on the Swift side is `MuscleWorkTests`, which asserts the same battery against
 * the same values, so drift is caught whichever side moves.
 */
class MuscleWorkTest {

    private fun row(
        ord: Int,
        exercise: String,
        primary: LiftMuscle? = null,
        secondary: List<LiftMuscle> = emptyList(),
        w: Double? = null,
        r: Int? = null,
        rpe: Double? = null,
        warmup: Boolean = false,
    ) = LiftMetrics.Row(ord, exercise, warmup, w, r, rpe, primary, secondary)

    private fun fmt(pairs: List<Pair<LiftMuscle, Double>>): String =
        pairs.joinToString(",") { "${it.first.name}:${it.second}" }

    private fun fmtMap(m: Map<LiftMuscle, Double>): String =
        m.keys.sortedBy { it.name }
            .joinToString(",") { "${it.name}=${String.format(Locale.US, "%.4f", m[it])}" }

    private fun actual(): String {
        val out = StringBuilder()

        // --- credits() battery ---
        out.append("credits1=").append(fmt(MuscleWork.credits("Bench Press", LiftMuscle.chest,
            listOf(LiftMuscle.triceps, LiftMuscle.frontDelts)))).append('\n')
        out.append("credits2=").append(fmt(MuscleWork.credits("Row", LiftMuscle.lats,
            emptyList()))).append('\n')
        out.append("credits3=").append(fmt(MuscleWork.credits("Whatever", null,
            listOf(LiftMuscle.biceps, LiftMuscle.forearms)))).append('\n')
        out.append("credits4=").append(fmt(MuscleWork.credits("Bench Press", null,
            emptyList()))).append('\n')
        out.append("credits5=").append(fmt(MuscleWork.credits("Leg Curl", null,
            emptyList()))).append('\n')
        out.append("credits6=").append(fmt(MuscleWork.credits("Neck Curl", null,
            emptyList()))).append('\n')
        out.append("credits7=").append(fmt(MuscleWork.credits("Incomprehensible", null,
            emptyList()))).append('\n')
        out.append("credits8=").append(fmt(MuscleWork.credits("Squat", null,
            emptyList()))).append('\n')
        // stored primary repeats inside secondaries — must credit once
        out.append("credits9=").append(fmt(MuscleWork.credits("X", LiftMuscle.triceps,
            listOf(LiftMuscle.triceps)))).append('\n')

        // --- primaryMovers() battery ---
        out.append("pm1=").append(MuscleWork.primaryMovers("X", LiftMuscle.glutes)
            .joinToString(",") { it.name }).append('\n')
        out.append("pm2=").append(MuscleWork.primaryMovers("Overhead Press", null)
            .joinToString(",") { it.name }).append('\n')
        out.append("pm3=").append(MuscleWork.primaryMovers("Neck Curl", null)
            .joinToString(",") { it.name }).append('\n')

        // --- summarize() battery ---
        val sets = listOf(
            row(0, "Bench Press", primary = LiftMuscle.chest,
                secondary = listOf(LiftMuscle.triceps, LiftMuscle.frontDelts),
                w = 80.0, r = 8, rpe = 8.0),
            row(1, "Bench Press", primary = LiftMuscle.chest,
                secondary = listOf(LiftMuscle.triceps), w = 90.0, r = 5, rpe = 9.0),
            row(2, "Squat", w = 100.0, r = 10, rpe = 7.5),                    // inferred
            row(3, "Squat", w = 100.0, r = 3),                                // inferred, no rpe
            row(4, "Neck Curl", w = 10.0, r = 12),                            // unattributable
            row(5, "Barbell Curl", w = 30.0, r = 1),                          // inferred, reps=1
            row(6, "Warmup Set", w = 20.0, r = 10, warmup = true),            // skipped
            row(7, "Skipped Set", w = 60.0, r = 0),                           // skipped
            row(8, "No Reps Set", w = 50.0, r = null),                        // performed (reps null)
            row(9, "Heavy Single", primary = LiftMuscle.quads, w = 140.0, r = 1, rpe = 10.0),
        )
        val s = MuscleWork.summarize(sets)
        out.append("sets=${s.sets}\n")
        out.append("mapped=${s.mappedSets}\n")
        out.append("rated=${s.ratedSets}\n")
        out.append("credited=").append(fmtMap(s.credited)).append('\n')
        out.append("best1rm=").append(fmtMap(s.bestOneRepMaxKg)).append('\n')
        return out.toString()
    }

    @Test
    fun rollupMatchesTheSwiftTwinVerbatim() {
        // Verbatim stdout of the Swift build. Do not hand-edit: regenerate from the oracle.
        val expected = """
            credits1=chest:1.0,triceps:0.5,frontDelts:0.5
            credits2=lats:1.0
            credits3=biceps:0.5,forearms:0.5
            credits4=chest:1.0,triceps:1.0
            credits5=hamstrings:1.0
            credits6=
            credits7=
            credits8=quads:1.0,glutes:1.0
            credits9=triceps:1.0
            pm1=glutes
            pm2=frontDelts,sideDelts,rearDelts,triceps
            pm3=
            sets=8
            mapped=6
            rated=4
            credited=biceps=1.0000,chest=2.0000,frontDelts=0.5000,glutes=2.0000,quads=3.0000,triceps=1.0000
            best1rm=biceps=30.0000,chest=105.0000,glutes=133.3333,quads=140.0000
        """.trimIndent() + "\n"

        assertEquals(expected, actual())
    }

    /** The degenerate state a stored row could hold: secondaries without a primary still count as
     *  stored attribution rather than falling through to name inference. */
    @Test
    fun secondaryOnlySetsCreditAtHalf() {
        assertEquals(
            listOf(LiftMuscle.biceps to 0.5, LiftMuscle.forearms to 0.5),
            MuscleWork.credits("Bench Press", null,
                listOf(LiftMuscle.biceps, LiftMuscle.forearms)),
        )
    }

    /** The e1RM belongs to the exercise, so it never lands on a muscle the set only assisted. */
    @Test
    fun oneRepMaxIgnoresSecondaryCredit() {
        val s = MuscleWork.summarize(
            listOf(row(0, "Bench Press", primary = LiftMuscle.chest,
                secondary = listOf(LiftMuscle.triceps), w = 100.0, r = 5)),
        )
        assertEquals(mapOf(LiftMuscle.chest to 100.0 * (1.0 + 5.0 / 30.0)), s.bestOneRepMaxKg)
    }
}
