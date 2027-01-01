package com.mova.ble

/**
 * WHOOP firmware builds reported to lock the strap to the official app.
 *
 * 50.43.1.0 and 50.43.2.0 force an auto-update through the official app that drops third-party BLE
 * access — the same wall Forge warns about, and MOVA users on those builds hit it identically. The
 * check is display-only: it never writes to the strap, so the BLE safety contract does not gate it.
 *
 * Pure so the check is unit-tested with no strap and stays byte-identical across platforms. Swift
 * twin: `FirmwareAdvisory`.
 */
object FirmwareAdvisory {

    /**
     * Exact-match set. Neighbouring builds are unverified, and flagging an unverified build would be
     * the same dishonesty the warning exists to prevent. Adding a build here is a curated act: name
     * the report it came from in the commit message.
     */
    val lockRiskVersions: Set<String> = setOf("50.43.1.0", "50.43.2.0")

    /**
     * True when [firmware] names a known strap-locking build. Unknown or blank firmware never flags —
     * no string means no warning, not a guess.
     */
    fun isLockRisk(firmware: String?): Boolean {
        val trimmed = firmware?.trim() ?: return false
        return trimmed.isNotEmpty() && trimmed in lockRiskVersions
    }
}
