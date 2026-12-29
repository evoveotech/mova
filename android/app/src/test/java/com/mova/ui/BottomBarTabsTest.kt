package com.mova.ui

import androidx.compose.ui.graphics.Color
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class BottomBarTabsTest {
    @Test
    fun primaryTabsAreTodayTrainingSleepHealthMore() {
        assertEquals(
            listOf(Destination.Today, Destination.Workouts, Destination.Sleep, Destination.HealthHome, Destination.More),
            primaryTabs.map { it.dest },
        )
        assertTrue(primaryTabs.all { it.labelRes != 0 })
        assertTrue(primaryTabs.all { it.icon != it.iconActive || it.dest == Destination.More })
    }

    @Test
    fun eachPrimaryAreaKeepsItsOwnAccent() {
        // The open tab's glyph and label read in its area colour; the same pairs the iOS bar uses.
        assertEquals(Color(0xFF007AFF), tabAccent(Destination.Today, dark = false))
        assertEquals(Color(0xFF0A84FF), tabAccent(Destination.Today, dark = true))
        assertEquals(Color(0xFFF05A00), tabAccent(Destination.Workouts, dark = false))
        assertEquals(Color(0xFFFF7A00), tabAccent(Destination.Workouts, dark = true))
        assertEquals(Color(0xFF5856D6), tabAccent(Destination.Sleep, dark = false))
        assertEquals(Color(0xFF7D7AFF), tabAccent(Destination.Sleep, dark = true))
        assertEquals(Color(0xFF13896B), tabAccent(Destination.HealthHome, dark = false))
        assertEquals(Color(0xFF3DDC97), tabAccent(Destination.HealthHome, dark = true))
        // The catch-all More tab takes the chrome accent instead of its own hue.
        assertEquals(Color.Unspecified, tabAccent(Destination.More, dark = false))
        assertEquals(Color.Unspecified, tabAccent(Destination.More, dark = true))
    }
}
