package com.mova.ingest

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Pins the measured-denominator contract for imported sleep efficiency: no missing denominator may
 *  silently become a perfect score. Mirrors Swift `WearableImporter.measuredSleepEfficiency`. */
class HealthConnectSleepEfficiencyTest {
    @Test fun measuredSessionSpanSuppliesTheDenominator() {
        assertEquals(0.8, HealthConnectImporter.measuredSleepEfficiency(400.0, 500.0, null)!!, 1e-9)
    }

    @Test fun measuredAwakeMinutesAreTheFallbackDenominator() {
        assertEquals(0.8, HealthConnectImporter.measuredSleepEfficiency(400.0, null, 100.0)!!, 1e-9)
    }

    @Test fun missingDenominatorStaysNullRatherThanPerfect() {
        assertNull(HealthConnectImporter.measuredSleepEfficiency(400.0, null, null))
        assertNull(HealthConnectImporter.measuredSleepEfficiency(400.0, null, 0.0))
        assertNull(HealthConnectImporter.measuredSleepEfficiency(null, 500.0, null))
    }

    @Test fun overlappingSourceWritesClampAtOne() {
        assertEquals(1.0, HealthConnectImporter.measuredSleepEfficiency(500.0, 400.0, null)!!, 1e-9)
    }
}
