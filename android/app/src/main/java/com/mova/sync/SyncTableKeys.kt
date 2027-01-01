package com.mova.sync

/**
 * Spec 010 — natural-key (conflict) columns per syncable table, in server
 * `TableRegistry` order. The blind index HMACs a canonical `col=value` string
 * over these columns, so the lists must match the server registry exactly.
 * Twin of iOS `SyncTableKeys.swift` — keep identical.
 */
object SyncTableKeys {
    val NATURAL_KEYS: Map<String, List<String>> = mapOf(
        "device" to listOf("id"),
        "hr_sample" to listOf("device_id", "ts"),
        "rr_interval" to listOf("device_id", "ts", "rr_ms", "seq"),
        "event" to listOf("device_id", "ts", "kind"),
        "battery" to listOf("device_id", "ts"),
        "spo2_sample" to listOf("device_id", "ts"),
        "skin_temp_sample" to listOf("device_id", "ts"),
        "resp_sample" to listOf("device_id", "ts"),
        "gravity_sample" to listOf("device_id", "ts"),
        "step_sample" to listOf("device_id", "ts"),
        "ppg_hr_sample" to listOf("device_id", "ts"),
        "sleep_state_sample" to listOf("device_id", "ts"),
        "raw_batch" to listOf("batch_id"),
        "cursors" to listOf("name"),
        "sleep_session" to listOf("device_id", "start_ts"),
        "daily_metric" to listOf("device_id", "day"),
        "journal" to listOf("device_id", "day", "question"),
        "workout" to listOf("device_id", "start_ts", "sport"),
        "apple_daily" to listOf("device_id", "day"),
        "metric_series" to listOf("device_id", "day", "key"),
        "paired_device" to listOf("id"),
        "day_ownership" to listOf("day"),
        "lab_marker" to listOf("id"),
        "live_session" to listOf("device_id", "start_ts"),
        "dismissed_workout" to listOf("device_id", "start_ts"),
        "dismissed_sleep" to listOf("device_id", "start_ts"),
        "ppg_waveform_sample" to listOf("device_id", "ts"),
        "apple_step_hour" to listOf("device_id", "ts"),
        "coach_message" to listOf("id"),
        "oura_raw" to listOf("device_id", "endpoint", "document_id"),
        "score_input_provenance" to listOf("device_id", "day", "key"),
        "raw_imu_sample" to listOf("device_id", "ts"),
        "v18_aux_sample" to listOf("device_id", "ts"),
        "lift_exercise" to listOf("id"),
        "lift_program" to listOf("id"),
        "lift_program_item" to listOf("id"),
        "lift_session" to listOf("id"),
        "lift_set" to listOf("id"),
        "ecg_waveform_sample" to listOf("device_id", "ts", "sequence"),
        "body_weight_entry" to listOf("id"),
        "food_entry" to listOf("id"),
        "fasting_window" to listOf("id"),
        "medication" to listOf("id"),
        "medication_dose" to listOf("id"),
    )
}
