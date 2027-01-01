package com.mova.ble

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Pins the strap-locking-firmware check. Swift twin: `FirmwareAdvisoryTests`.
 *
 * 50.43.1.0/50.43.2.0 are the WHOOP builds reported to lock the strap to the official app and force
 * an auto-update; a user on either build needs the warning BEFORE they open the official app, which
 * is why the Devices card flags it rather than the release notes.
 */
class FirmwareAdvisoryTest {

    @Test
    fun `the two reported builds are flagged`() {
        assertTrue(FirmwareAdvisory.isLockRisk("50.43.1.0"))
        assertTrue(FirmwareAdvisory.isLockRisk("50.43.2.0"))
    }

    @Test
    fun `neighbouring and unverified builds are not flagged`() {
        // A 50.43.x patch build we have no report on must NOT flag — the warning is only honest while
        // it names verified builds.
        assertFalse(FirmwareAdvisory.isLockRisk("50.43.3.0"))
        assertFalse(FirmwareAdvisory.isLockRisk("50.43.0.0"))
        assertFalse(FirmwareAdvisory.isLockRisk("50.42.1.0"))
        assertFalse(FirmwareAdvisory.isLockRisk("51.0.0.0"))
        assertFalse(FirmwareAdvisory.isLockRisk("41.17.6.0")) // the 4.0 build in FirmwareAttributionTest
    }

    @Test
    fun `unknown or blank firmware never flags`() {
        assertFalse(FirmwareAdvisory.isLockRisk(null))
        assertFalse(FirmwareAdvisory.isLockRisk(""))
        assertFalse(FirmwareAdvisory.isLockRisk("   "))
    }

    @Test
    fun `surrounding whitespace still matches`() {
        // DIS strings can arrive with edge whitespace; trimming must happen before the set lookup.
        assertTrue(FirmwareAdvisory.isLockRisk(" 50.43.1.0 "))
    }
}
