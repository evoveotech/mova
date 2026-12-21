package com.mova.sync

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * Pins the camelCase↔snake_case name mapping the hosted-sync bridge relies on
 * — a drift between this and the iOS `SyncNameMapTests` (same cases) would
 * silently corrupt columns in both directions.
 */
class SyncNameMapTest {

    @Test
    fun camelToSnake() {
        val cases = listOf(
            "ts" to "ts",
            "deviceId" to "device_id",
            "startTs" to "start_ts",
            "rrMs" to "rr_ms",
            "avgSdnn" to "avg_sdnn",
            "skinTempC" to "skin_temp_c",
            "stagesJson" to "stages_json",
            "payloadJson" to "payload_json",
            "aux1Raw" to "aux1_raw",
            "v18AuxSample" to "v18_aux_sample",
            "hrvSd" to "hrv_sd",
            "userEdited" to "user_edited",
            "answeredYes" to "answered_yes",
            "vo2max" to "vo2max",
            "hrSample" to "hr_sample",
            "appleStepHour" to "apple_step_hour",
            "metricSeries" to "metric_series",
            "URLValue" to "url_value",
        )
        for ((input, expected) in cases) {
            assertEquals("camelToSnake($input)", expected, SyncNameMap.camelToSnake(input))
        }
    }

    @Test
    fun snakeToCamel() {
        val cases = listOf(
            "ts" to "ts",
            "device_id" to "deviceId",
            "start_ts" to "startTs",
            "rr_ms" to "rrMs",
            "avg_sdnn" to "avgSdnn",
            "skin_temp_c" to "skinTempC",
            "stages_json" to "stagesJson",
            "aux1_raw" to "aux1Raw",
            "v18_aux_sample" to "v18AuxSample",
            "user_edited" to "userEdited",
            "answered_yes" to "answeredYes",
            "vo2max" to "vo2max",
            "hr_sample" to "hrSample",
            "apple_step_hour" to "appleStepHour",
            "metric_series" to "metricSeries",
        )
        for ((input, expected) in cases) {
            assertEquals("snakeToCamel($input)", expected, SyncNameMap.snakeToCamel(input))
        }
    }

    @Test
    fun everySyncStreamTableRoundTrips() {
        for (wire in SyncStreams.ALL) {
            assertEquals(wire, SyncNameMap.wireTable(SyncNameMap.mobileTable(wire)))
        }
    }

    @Test
    fun wireRowDropsServerManagedColumns() {
        val local = mapOf<String, Any?>(
            "deviceId" to "galaxy-watch", "ts" to 1_700_000_000L, "bpm" to 62L,
        )
        val wire = SyncNameMap.toWireRow(local)
        assertEquals("galaxy-watch", wire["device_id"])
        assertEquals(1_700_000_000L, wire["ts"])
        assertEquals(62L, wire["bpm"])
        assertFalse(wire.keys.contains("user_id"))
    }

    @Test
    fun localRowDropsServerManagedColumns() {
        val pulled = mapOf<String, Any?>(
            "user_id" to "c7cc15ed", "device_id" to "galaxy-watch",
            "ts" to 1_700_000_000L, "bpm" to 62L,
            "server_updated_at" to 1_700_000_001L, "synced" to 1L,
        )
        val local = SyncNameMap.toLocalRow(pulled)
        assertEquals("galaxy-watch", local["deviceId"])
        assertEquals(1_700_000_000L, local["ts"])
        assertEquals(62L, local["bpm"])
        assertNull(local["userId"])
        assertNull(local["serverUpdatedAt"])
        // `synced` is NOT in the managed set — it survives conversion and is
        // dropped later by the table_info column whitelist.
        assertEquals(1L, local["synced"])
    }
}
