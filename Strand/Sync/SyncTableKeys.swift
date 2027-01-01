import Foundation

/// Spec 010 — natural-key (conflict) columns per syncable table, in server
/// `TableRegistry` order. The blind index HMACs a canonical `col=value` string
/// over these columns, so the lists must match the server registry exactly.
/// Twin of Android `SyncTableKeys.kt` — keep identical.
enum SyncTableKeys {
    static let naturalKeys: [String: [String]] = [
        "device": ["id"],
        "hr_sample": ["device_id", "ts"],
        "rr_interval": ["device_id", "ts", "rr_ms", "seq"],
        "event": ["device_id", "ts", "kind"],
        "battery": ["device_id", "ts"],
        "spo2_sample": ["device_id", "ts"],
        "skin_temp_sample": ["device_id", "ts"],
        "resp_sample": ["device_id", "ts"],
        "gravity_sample": ["device_id", "ts"],
        "step_sample": ["device_id", "ts"],
        "ppg_hr_sample": ["device_id", "ts"],
        "sleep_state_sample": ["device_id", "ts"],
        "raw_batch": ["batch_id"],
        "cursors": ["name"],
        "sleep_session": ["device_id", "start_ts"],
        "daily_metric": ["device_id", "day"],
        "journal": ["device_id", "day", "question"],
        "workout": ["device_id", "start_ts", "sport"],
        "apple_daily": ["device_id", "day"],
        "metric_series": ["device_id", "day", "key"],
        "paired_device": ["id"],
        "day_ownership": ["day"],
        "lab_marker": ["id"],
        "live_session": ["device_id", "start_ts"],
        "dismissed_workout": ["device_id", "start_ts"],
        "dismissed_sleep": ["device_id", "start_ts"],
        "ppg_waveform_sample": ["device_id", "ts"],
        "apple_step_hour": ["device_id", "ts"],
        "coach_message": ["id"],
        "oura_raw": ["device_id", "endpoint", "document_id"],
        "score_input_provenance": ["device_id", "day", "key"],
        "raw_imu_sample": ["device_id", "ts"],
        "v18_aux_sample": ["device_id", "ts"],
        "lift_exercise": ["id"],
        "lift_program": ["id"],
        "lift_program_item": ["id"],
        "lift_session": ["id"],
        "lift_set": ["id"],
        "ecg_waveform_sample": ["device_id", "ts", "sequence"],
        "body_weight_entry": ["id"],
        "food_entry": ["id"],
        "fasting_window": ["id"],
        "medication": ["id"],
        "medication_dose": ["id"],
    ]
}
