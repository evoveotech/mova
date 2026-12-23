package com.mova.ingest

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant
import java.time.LocalDate

class RecommendationImportEvidenceTest {
    private val cycleHeader =
        "Cycle start time,Cycle timezone,Wake onset,Asleep duration (min),Sleep need (min),Heart rate variability (ms),Resting heart rate (bpm)"
    private val cycle = "2026-12-10 22:30:00,+01:00,2026-12-11 06:30:00,420,480,45,58"
    private val sleepHeader = "Cycle start time,Cycle timezone,Sleep onset,Wake onset,Nap,Asleep duration (min)"
    private val sleep = "2026-12-10 22:30:00,+01:00,2026-12-10 22:40:00,2026-12-11 06:30:00,false,420"

    private fun join(sleepRows: String = sleep, cycleRows: String = cycle) = recommendationNights(
        CsvTable.fromData((cycleHeader + "\n" + cycleRows).toByteArray()),
        CsvTable.fromData((sleepHeader + "\n" + sleepRows).toByteArray()),
        "my-whoop",
    )

    @Test
    fun matchingRawCycleKeepsBothSourceTimesAndAllEvidence() {
        val night = join().single()
        assertEquals(LocalDate.parse("2026-12-11"), night.wakeDay)
        assertEquals(Instant.parse("2026-12-10T21:40:00Z"), night.startedAt)
        assertEquals(Instant.parse("2026-12-11T05:30:00Z"), night.endedAt)
        assertEquals(420.0, night.asleepMinutes)
        assertEquals(480.0, night.needMinutes)
        assertEquals(45.0, night.hrv)
        assertEquals(58, night.restingHr)
    }

    @Test
    fun sameDateDoesNotReplaceCycleIdentityAndNapsDoNotQualify() {
        assertTrue(join(sleep.replace("06:30:00", "06:31:00")).isEmpty())
        assertTrue(join(sleep.replace("false", "true")).isEmpty())
        assertTrue(join(sleep.replace("false", "")).isEmpty())
    }

    @Test
    fun conflictsAreRejectedAndIdenticalDuplicatesAreStable() {
        assertEquals(join(), join("$sleep\n$sleep", "$cycle\n$cycle"))
        assertTrue(join("$sleep\n${sleep.replace(",420", ",409")}").isEmpty())
        assertTrue(join(cycleRows = "$cycle\n${cycle.replace(",480", ",450")}").isEmpty())
        assertNull(join(sleep.replace(",420", ",409")).single().asleepMinutes)
    }

    @Test
    fun dateOnlyAndAmbiguousOffsetsDoNotBecomeObservations() {
        assertTrue(join(sleep.replace("2026-12-11 06:30:00", "2026-12-11")).isEmpty())
        assertTrue(join(sleep.replace("+01:00", "unverified")).isEmpty())
        assertTrue(join(sleep.replace("+01:00", "")).isEmpty())
    }

    @Test
    fun distinctCyclesWithOtherwiseIdenticalEvidenceStillConflict() {
        val alternateCycle = cycle.replace("22:30:00", "22:34:00")
        val alternateSleep = sleep.replace("22:30:00", "22:34:00")
        assertTrue(join("$sleep\n$alternateSleep", "$cycle\n$alternateCycle").isEmpty())
    }
}
