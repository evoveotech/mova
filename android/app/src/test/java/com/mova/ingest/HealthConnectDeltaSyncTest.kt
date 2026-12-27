package com.mova.ingest

import androidx.health.connect.client.records.HeartRateRecord
import androidx.health.connect.client.records.SleepSessionRecord
import androidx.health.connect.client.records.StepsRecord
import androidx.health.connect.client.records.WeightRecord
import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test

/**
 * Pure coverage for the #026 delta-sync helpers: the record-type signature that guards a
 * stored changes token, and the padded window start a narrowed import reads from. The
 * token chain itself (`probeChanges`) needs a live HealthConnectClient and is exercised
 * on-device only.
 */
class HealthConnectDeltaSyncTest {

    private val zone = ZoneId.of("Europe/London")

    @Test
    fun changesSignatureIsOrderIndependentAndSetSpecific() {
        val a = setOf(StepsRecord::class, HeartRateRecord::class)
        val b = setOf(HeartRateRecord::class, StepsRecord::class)
        val c = setOf(HeartRateRecord::class, StepsRecord::class, WeightRecord::class)

        assertEquals(HealthConnectImporter.changesSignature(a), HealthConnectImporter.changesSignature(b))
        assertNotEquals(HealthConnectImporter.changesSignature(a), HealthConnectImporter.changesSignature(c))
    }

    @Test
    fun changesSignatureCoversEverySelectedCategory() {
        val recovery = HealthConnectImporter.recordTypesFor(
            setOf(HealthConnectImporter.ImportCategory.RECOVERY),
        )
        val all = HealthConnectImporter.recordTypesFor(HealthConnectImporter.ALL_CATEGORIES)

        // A narrowed selection mints a different signature than the full set — the stored
        // token can never be mistaken as covering types it wasn't built for.
        assertNotEquals(
            HealthConnectImporter.changesSignature(recovery),
            HealthConnectImporter.changesSignature(all),
        )
    }

    @Test
    fun paddedDayStartPadsOneDayBackFromTheTouchedDay() {
        // The touched day is a record-offset local key (#1002); the read start must reach a
        // day earlier in the phone zone so a record whose offset sits east of it is still in
        // the window — the same slack refreshTodaySteps takes.
        val start = HealthConnectImporter.paddedDayStart("2026-12-20", zone)

        assertEquals(
            LocalDate.parse("2026-12-19").atStartOfDay(zone).toInstant(),
            start,
        )
    }

    @Test
    fun paddedDayStartCrossesMonthAndYearBoundaries() {
        assertEquals(
            LocalDate.parse("2025-12-31").atStartOfDay(zone).toInstant(),
            HealthConnectImporter.paddedDayStart("2026-01-01", zone),
        )
    }
}
