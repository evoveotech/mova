package com.mova.ble

import com.mova.data.PairedDeviceRow
import com.mova.data.SourceKind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Pins the DETERMINISTIC pieces of the unlisted clean-room BLE drivers: the Huami custom HR parse,
 * the brand recogniser, and the SourceKind routing for the Huami tier. The live BLE I/O itself can't be
 * unit-tested on the JVM (android.bluetooth needs a real radio + a real band), so these tests cover the
 * pure logic the drivers stand on. Faithful Kotlin twin of StrandTests/UnlistedDriversTests.swift,
 * mirroring the [StandardHeartRate] / [FitnessMachine] test discipline.
 */
class UnlistedDriversTest {

    private fun bytes(vararg v: Int): ByteArray = ByteArray(v.size) { v[it].toByte() }

    // MARK: - Huami custom HR parse

    @Test
    fun huamiTwoByteStatusHr() {
        // [status, hr] — byte 0 is a status/flags byte, byte 1 the bpm.
        assertEquals(72, HuamiHeartRate.parse(bytes(0x00, 72)))
        assertEquals(58, HuamiHeartRate.parse(bytes(0x10, 58)))   // non-zero status ignored
    }

    @Test
    fun huamiOneByteHr() {
        assertEquals(65, HuamiHeartRate.parse(bytes(65)))
    }

    @Test
    fun huamiNoReadingSentinelsAreNull() {
        // 0 = "no reading" → null (we show "—", never a fake 0). 255 = off-wrist / no-contact → null.
        assertNull(HuamiHeartRate.parse(bytes(0x00, 0)))
        assertNull(HuamiHeartRate.parse(bytes(0)))
        assertNull(HuamiHeartRate.parse(bytes(0x00, 255)))
        assertNull(HuamiHeartRate.parse(bytes(255)))
    }

    @Test
    fun huamiEmptyIsNull() {
        assertNull(HuamiHeartRate.parse(ByteArray(0)))
    }

    @Test
    fun huamiHighValueParses() {
        // The caller's 30..220 gate (not the parser) drops out-of-physiology values.
        assertEquals(200, HuamiHeartRate.parse(bytes(0x00, 200)))
    }

    /// The Swift and Kotlin parsers must agree byte-for-byte on the same fixture (cross-platform parity).
    @Test
    fun huamiCrossPlatformParity() {
        // Same fixtures asserted in the Swift twin.
        assertEquals(72, HuamiHeartRate.parse(bytes(0x00, 72)))
        assertEquals(65, HuamiHeartRate.parse(bytes(65)))
        assertNull(HuamiHeartRate.parse(bytes(0x00, 255)))
    }

    // MARK: - Brand recognition

    @Test
    fun recogniseAmazfitFamily() {
        assertEquals(UnlistedBrand.AMAZFIT, UnlistedBrand.recognise("Amazfit GTR 4"))
        assertEquals(UnlistedBrand.AMAZFIT, UnlistedBrand.recognise("Amazfit Helio Ring"))
        assertEquals(UnlistedBrand.AMAZFIT, UnlistedBrand.recognise("Zepp E"))
    }

    @Test
    fun recogniseMiBand() {
        assertEquals(UnlistedBrand.MI_BAND, UnlistedBrand.recognise("Mi Band 7"))
        assertEquals(UnlistedBrand.MI_BAND, UnlistedBrand.recognise("Xiaomi Smart Band 8"))
    }

    @Test
    fun recogniseGarmin() {
        // Same discovery inputs and routing assertions as UnlistedDriversTests.swift.
        for (name in listOf("Garmin Instinct 2", "Garmin Forerunner 265", "FORERUNNER 265",
                            "fenix 7", "fēnix 7", "vívoactive 5", "Venu 3", "Instinct 2", "epix Pro", "vívosmart 5", "HRM-Pro")) {
            val brand = UnlistedBrand.recognise(name)
            assertEquals(name, UnlistedBrand.GARMIN, brand)
            assertEquals(name, SourceKind.liveBLE, brand?.sourceKind)
            assertEquals(name, "garmin", brand?.idPrefix)
            assertEquals(name, true, brand?.canStreamLiveHR)
        }
    }

    @Test
    fun garminRecognitionDoesNotCaptureOtherBrands() {
        assertEquals(UnlistedBrand.AMAZFIT, UnlistedBrand.recognise("Amazfit GTS"))
        for (name in listOf("Polar H10", "Wahoo TICKR", "Some Random Speaker", "", "   ")) {
            assertNull(name, UnlistedBrand.recognise(name))
        }
    }

    @Test
    fun recogniseOura() {
        assertEquals(UnlistedBrand.OURA, UnlistedBrand.recognise("Oura Ring"))
    }

    @Test
    fun unknownNameIsNull() {
        // A Polar HR strap is the GENERIC path, not this tier.
        assertNull(UnlistedBrand.recognise("Polar H10"))
        assertNull(UnlistedBrand.recognise(""))
        assertNull(UnlistedBrand.recognise("Some Random Speaker"))
    }

    @Test
    fun onlyOuraCannotStreamLive() {
        assertFalse(UnlistedBrand.OURA.canStreamLiveHR)
        assertTrue(UnlistedBrand.AMAZFIT.canStreamLiveHR)
        assertTrue(UnlistedBrand.MI_BAND.canStreamLiveHR)
        assertTrue(UnlistedBrand.GARMIN.canStreamLiveHR)
    }

    // MARK: - Garmin is the standard path, not a proprietary one

    @Test
    fun garminBroadcastGuidanceExists() {
        assertTrue(GarminBroadcast.broadcastHint.isNotEmpty())
    }

    // MARK: - SourceKind routing

    private fun row(id: String, brand: String, sourceKind: SourceKind) = PairedDeviceRow(
        id = id, brand = brand, model = "x", nickname = null, peripheralId = "AA",
        sourceKind = sourceKind.name, capabilities = "hr", status = "paired", addedAt = 0, lastSeenAt = 0,
    )

    /// A `huami` device is NOT a WHOOP, so the SourceCoordinator routes it to a non-WHOOP source — the
    /// WHOOP path is never stolen by an Amazfit / Mi Band.
    @Test
    fun huamiSourceKindIsNotWhoop() {
        val huami = row("huami-1", "Amazfit", SourceKind.huami)
        assertFalse(SourceCoordinator.isWhoop(huami))
        assertFalse(SourceCoordinator.isWhoop("huami-1", listOf(huami)))
        // The enum name is stable for the cross-platform store encoding.
        assertEquals("huami", SourceKind.huami.name)
    }

    /// A Garmin row is a plain `liveBLE` device (standard broadcast HR), branded "Garmin", non-WHOOP.
    @Test
    fun garminSourceKindIsLiveBleNonWhoop() {
        val garmin = row("garmin-1", "Garmin", SourceKind.liveBLE)
        assertFalse(SourceCoordinator.isWhoop(garmin))
        assertFalse(SourceCoordinator.isWhoop("garmin-1", listOf(garmin)))
    }
}
