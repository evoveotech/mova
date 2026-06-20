package com.noop.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Pins the persisted last-sync sentinel without requiring Android SharedPreferences in a JVM test. */
class LastStrapSyncSentinelTest {
    @Test
    fun unsetOrNonPositiveIsNull() {
        assertNull(NoopPrefs.sanitizeStoredSync(0L))
        assertNull(NoopPrefs.sanitizeStoredSync(-1L))
    }

    @Test
    fun positiveStoredValuePassesThrough() {
        assertEquals(1_780_000_000L, NoopPrefs.sanitizeStoredSync(1_780_000_000L))
    }
}
