package com.noop.ui

import org.junit.Assert.assertEquals
import org.junit.Test

class WorkoutAudioFormatterTest {

    @Test
    fun splitDistanceFollowsUnitSystem() {
        assertEquals(1000.0, WorkoutAudioFormatter.splitDistanceMeters(UnitSystem.METRIC), 1e-9)
        assertEquals(1609.344, WorkoutAudioFormatter.splitDistanceMeters(UnitSystem.IMPERIAL), 1e-9)
    }

    @Test
    fun paceSpeechUsesSelectedUnit() {
        assertEquals("5 minutes per kilometer", WorkoutAudioFormatter.paceSpeech(300.0, UnitSystem.METRIC))
        assertEquals("8 minutes and 3 seconds per mile", WorkoutAudioFormatter.paceSpeech(300.0, UnitSystem.IMPERIAL))
    }

    @Test
    fun totalDistanceSpeechUsesPluralization() {
        assertEquals("1 kilometer total", WorkoutAudioFormatter.totalDistanceSpeech(1000.0, UnitSystem.METRIC))
        assertEquals("2 kilometers total", WorkoutAudioFormatter.totalDistanceSpeech(2000.0, UnitSystem.METRIC))
    }

    @Test
    fun honorificUsesExistingSexField() {
        assertEquals("meneer", WorkoutAudioFormatter.coachHonorific("male"))
        assertEquals("mevrouw", WorkoutAudioFormatter.coachHonorific("female"))
        assertEquals(null, WorkoutAudioFormatter.coachHonorific("nonbinary"))
    }
}
