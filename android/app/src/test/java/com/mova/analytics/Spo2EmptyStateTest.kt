package com.mova.analytics

import com.mova.protocol.DeviceFamily
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * The SpO₂ empty-state reason decision — every cell of the (family × isOura × toggle) table,
 * pinned so the Swift twin's table cannot drift from it.
 *
 * Byte-parity twin of `Spo2EmptyStateTests` (`StrandAnalyticsTests`): same fixtures, same outcomes.
 */
class Spo2EmptyStateTest {

    /** A positively-identified WHOOP 4.0 can never produce a % — the reason holds either way. */
    @Test fun whoop4IsAlwaysStrapCannotReport() {
        for (on in listOf(false, true)) {
            for (oura in listOf(false, true)) {
                assertEquals(
                    Spo2EmptyReason.STRAP_CANNOT_REPORT,
                    Spo2EmptyState.reason(
                        whoopFamily = DeviceFamily.WHOOP4, activeIsOura = oura,
                        candidateDisplayOn = on))
            }
        }
    }

    /** A 5/MG with the toggle OFF is told the estimate exists — naming the switch beats implying more nights (#1617). */
    @Test fun whoop5ToggleOffNamesTheSwitch() {
        assertEquals(
            Spo2EmptyReason.ESTIMATE_AVAILABLE_OFF,
            Spo2EmptyState.reason(
                whoopFamily = DeviceFamily.WHOOP5, activeIsOura = false,
                candidateDisplayOn = false))
    }

    /** Same device, toggle ON: it is a data gap now, not a capability claim. */
    @Test fun whoop5ToggleOnIsADataGap() {
        assertEquals(
            Spo2EmptyReason.ESTIMATE_ON_NO_READING,
            Spo2EmptyState.reason(
                whoopFamily = DeviceFamily.WHOOP5, activeIsOura = false,
                candidateDisplayOn = true))
    }

    /**
     * An Oura ring IS an estimate source (`nightlySpo2CeilingMean`'s ceiling@100 `0x6F` mean) even
     * though `forRegistryDevice` returns null for it — the flag, not the family, carries that fact.
     */
    @Test fun ouraIsAnEstimateSource() {
        assertEquals(
            Spo2EmptyReason.ESTIMATE_AVAILABLE_OFF,
            Spo2EmptyState.reason(
                whoopFamily = null, activeIsOura = true, candidateDisplayOn = false))
        assertEquals(
            Spo2EmptyReason.ESTIMATE_ON_NO_READING,
            Spo2EmptyState.reason(
                whoopFamily = null, activeIsOura = true, candidateDisplayOn = true))
    }

    /**
     * An unestablished family must NEVER get generation copy (#171/#1086): no claim a 4.0 can't
     * produce, no promise of an estimate that may not exist.
     */
    @Test fun unknownFamilyStaysGeneric() {
        for (on in listOf(false, true)) {
            assertEquals(
                Spo2EmptyReason.GENERIC,
                Spo2EmptyState.reason(
                    whoopFamily = null, activeIsOura = false, candidateDisplayOn = on))
        }
    }

    /**
     * The raw red/IR pair is a v24 (WHOOP 4.0) decode ONLY: the 5/MG v18 layout has no such fields
     * and Oura's `0x6F` never lands in those columns. Unknown stays unknown — a legacy "WHOOP"
     * install could still be a 4.0.
     */
    @Test fun rawPairIsWhoop4Only() {
        assertEquals(true, Spo2EmptyState.rawCarriedByDevice(DeviceFamily.WHOOP4, false))
        assertEquals(true, Spo2EmptyState.rawCarriedByDevice(DeviceFamily.WHOOP4, true))
        assertEquals(false, Spo2EmptyState.rawCarriedByDevice(DeviceFamily.WHOOP5, false))
        assertEquals(false, Spo2EmptyState.rawCarriedByDevice(null, true))
        assertNull(Spo2EmptyState.rawCarriedByDevice(null, false))
    }
}
