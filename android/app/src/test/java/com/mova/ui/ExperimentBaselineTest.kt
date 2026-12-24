package com.mova.ui

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * The Personal Experiment baseline is the explicit-NO control set, not "every day that isn't a Yes":
 * a day the user never answered belongs to no comparison — padding the baseline with it could reach
 * STRONGER SIGNAL with zero explicit No days and disagree with Behaviour Effects on the same screen.
 * Twin of the Swift `ExperimentBaselineTests`: same vectors, same expected lists.
 */
class ExperimentBaselineTest {

    @Test
    fun neverAnsweredDaysAreNotControls() {
        val outcomeDays = setOf("2026-05-01", "2026-05-02", "2026-05-03", "2026-05-04")
        val controlDays = setOf("2026-05-01", "2026-05-03")
        assertEquals(
            listOf("2026-05-01", "2026-05-03"),
            experimentBaselineKeys(outcomeDays, controlDays, "2026-06-01", 14),
        )
    }

    @Test
    fun yesDaysAndOnOrAfterStartDaysStayOut() {
        val outcomeDays = setOf("2026-05-30", "2026-05-31", "2026-06-01", "2026-06-02")
        // Explicit NOs: the 30th counts; a No on/after the start is never baseline.
        val controlDays = setOf("2026-05-30", "2026-06-01", "2026-06-02")
        assertEquals(
            listOf("2026-05-30"),
            experimentBaselineKeys(outcomeDays, controlDays, "2026-06-01", 14),
        )
    }

    @Test
    fun spanKeepsTheNewestBaselineDays() {
        val outcomeDays = (1..10).map { "2026-05-%02d".format(it) }.toSet()
        assertEquals(
            listOf("2026-05-08", "2026-05-09", "2026-05-10"),
            experimentBaselineKeys(outcomeDays, outcomeDays, "2026-06-01", 3),
        )
    }

    @Test
    fun noControlDaysMeansNoBaseline() {
        val outcomeDays = setOf("2026-05-01", "2026-05-02")
        assertEquals(
            emptyList<String>(),
            experimentBaselineKeys(outcomeDays, emptySet(), "2026-06-01", 14),
        )
        // The span clamps to at least one — but only over real explicit-No days.
        assertEquals(
            emptyList<String>(),
            experimentBaselineKeys(outcomeDays, emptySet(), "2026-06-01", 0),
        )
    }
}
