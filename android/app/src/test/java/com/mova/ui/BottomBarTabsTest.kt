package com.mova.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class BottomBarTabsTest {
    @Test
    fun goalsFollowTheFirstFourPrimaryTabs() {
        assertEquals(
            listOf(Destination.Today, Destination.HealthHome, Destination.Workouts, Destination.Trends, Destination.Goals),
            primaryTabs.map { it.dest },
        )
        assertTrue(primaryTabs.all { it.labelRes != 0 })
    }
}
