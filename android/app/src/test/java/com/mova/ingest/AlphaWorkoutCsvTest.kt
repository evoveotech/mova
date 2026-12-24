package com.mova.ingest

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.ZoneId

internal fun alphaWorkoutFixture(): ByteArray {
    val relative = "Packages/StrandImport/Tests/StrandImportTests/Resources/alpha_progression_de.csv"
    return generateSequence(File(checkNotNull(System.getProperty("user.dir")))) { it.parentFile }
        .map { File(it, relative) }.first(File::isFile).readBytes()
}

class AlphaWorkoutCsvTest {
    private val zone = ZoneId.of("Europe/Berlin")

    @Test
    fun preservesSameMinuteWorkoutsAndSourceSetValues() {
        val result = AlphaWorkoutCsv.parse(alphaWorkoutFixture(), zone)
        val (upper, lower) = result.workouts
        assertTrue(result.warnings.isEmpty())
        assertEquals(1, result.skippedSets)
        assertEquals(upper.startTs, lower.startTs)
        assertNotEquals(upper.key, lower.key)
        assertEquals(listOf(0, 1), result.workouts.map { it.sourceOrdinal })
        assertEquals(listOf(43 * 60L, 67 * 60L), result.workouts.map { it.durationSeconds })
        assertEquals("Example; keep the quote \"here\"", upper.exercises.first().note)
        assertEquals("Demo custom exercise", lower.exercises.single().heading)
        assertEquals(listOf(1, 2), upper.exercises.first().sets.map { it.index })
        assertEquals(listOf("12,5", "+5"), upper.exercises.first().sets.map { it.originalKg })
        assertEquals(listOf(12.5, null), upper.exercises.first().sets.map { it.weightKg })
        assertEquals("+0", upper.exercises[1].sets.single().originalKg)
        assertNull(lower.exercises.single().sets.first().originalKg)
        assertEquals(listOf(10, 8), lower.exercises.single().sets.map { it.reps })
    }

    @Test
    fun identityDoesNotChangeWhenTimezoneOrLineEndingsChange() {
        val original = alphaWorkoutFixture()
        val reformatted = original.decodeToString().removePrefix("\uFEFF").replace("\n", "\r\n").toByteArray()
        val berlin = AlphaWorkoutCsv.parse(original, zone)
        val utc = AlphaWorkoutCsv.parse(reformatted, ZoneId.of("UTC"))
        assertEquals(berlin.workouts.map { it.key }, utc.workouts.map { it.key })
        assertNotEquals(berlin.workouts.first().startTs, utc.workouts.first().startTs)
    }

    @Test
    fun malformedFieldsAndDstAmbiguityAreReportedWithoutInventingValues() {
        val result = AlphaWorkoutCsv.parse(
            """
            "Valid";"2025-02-01 9:05 Uhr";"52 s"
            "1. Example"
            #;LB;WDH
            1;90;5
            #;KG;WDH
            1;garbage;8
            2;0;0
            "Ambiguous";"2025-10-26 2:30 Uhr";"2 Std."
            "1. Example"
            #;WDH
            1;8
            """.trimIndent().toByteArray(), zone,
        )
        assertEquals(listOf(AlphaWorkoutCsv.Problem.COLUMNS, AlphaWorkoutCsv.Problem.SET,
            AlphaWorkoutCsv.Problem.SET, AlphaWorkoutCsv.Problem.TIME_ZONE), result.warnings.map { it.problem })
        val set = result.workouts.single().exercises.single().sets.single()
        assertEquals(0, set.reps)
        assertEquals(0.0, checkNotNull(set.weightKg), 0.0)
    }

    @Test
    fun datePrefixedExerciseNoteIsStillAnExercise() {
        val result = AlphaWorkoutCsv.parse(
            """
            "1. Valid";"2025-02-01 9:05 Uhr";"52 s"
            "1. Example";"2025-01-03 use a lighter load"
            #;WDH
            1;8
            """.trimIndent().toByteArray(), zone,
        )
        assertTrue(result.warnings.isEmpty())
        assertEquals("2025-01-03 use a lighter load", result.workouts.single().exercises.single().note)
    }

    @Test(expected = IllegalArgumentException::class)
    fun rejectsAnUnclosedQuoteThatCouldSwallowTheNextWorkout() {
        AlphaWorkoutCsv.parse("\"unfinished".toByteArray(), zone)
    }

    @Test
    fun malformedWorkoutBoundaryDoesNotAttachSetsToPreviousSession() {
        val result = AlphaWorkoutCsv.parse(
            """
            "Valid";"2025-02-01 9:05 Uhr";"52 s"
            "1. Example"
            #;WDH
            1;8
            "2. Broken";"bad date";"2 Std."
            "1. Other"
            #;WDH
            1;7
            """.trimIndent().toByteArray(), zone,
        )
        assertEquals(8, result.workouts.single().exercises.single().sets.single().reps)
        assertEquals(AlphaWorkoutCsv.Problem.WORKOUT, result.warnings.single().problem)
    }
}
