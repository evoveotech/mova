package com.mova.ui

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import android.content.Context
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

// The Coach availability preference applies to the Today launcher and Coach destinations.
@RunWith(RobolectricTestRunner::class)
class CoachEnabledPrefDefaultTest {

    private val context: Context get() = RuntimeEnvironment.getApplication()

    @Test
    fun `an install that never touched the toggle has coach enabled`() {
        MovaPrefs.of(context).edit().remove(MovaPrefs.KEY_COACH_ENABLED).commit()
        assertTrue("unset must read as ON, or upgrades lose the tab", MovaPrefs.coachEnabled(context))
    }

    @Test
    fun `the stored value round-trips in both directions`() {
        MovaPrefs.setCoachEnabled(context, false)
        assertFalse(MovaPrefs.coachEnabled(context))
        MovaPrefs.setCoachEnabled(context, true)
        assertTrue(MovaPrefs.coachEnabled(context))
    }
}
