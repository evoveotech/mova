package com.mova.server.sync.registry;

import jakarta.annotation.PostConstruct;
import org.springframework.stereotype.Component;

import java.util.*;

/**
 * Registry of every syncable table: its columns (in DB order), the natural-key
 * columns that form the ON CONFLICT target, and whether the table has a `synced`
 * vestigial column. This drives the generic batch-upsert and pull SQL so we
 * don't need 26 hand-written entity classes.
 */
@Component
public class TableRegistry {

    private final Map<String, TableDescriptor> tables = new LinkedHashMap<>();

    /** Columns that are BYTEA in PostgreSQL and arrive as base64 strings from JSON. */
    private final Set<String> blobColumns = new HashSet<>();

    /**
     * Columns that are BOOLEAN in PostgreSQL. On-device these are INTEGER 0/1
     * (SQLite has no boolean type), so an upload may carry a JSON number where
     * the column expects a boolean — PostgreSQL rejects int → boolean in the
     * upsert. {@link #isBoolColumn} drives coercion in the upload path.
     */
    private final Set<String> boolColumns = new HashSet<>();

    @PostConstruct
    void init() {
        // Device registry
        register("device",
                List.of("id", "mac", "name", "first_seen", "last_seen"),
                List.of("id"));

        // Decoded streams
        register("hr_sample",
                List.of("device_id", "ts", "bpm", "synced"),
                List.of("device_id", "ts"));
        register("rr_interval",
                List.of("device_id", "ts", "rr_ms", "seq", "synced", "ord", "src_channel", "ts_suspect"),
                List.of("device_id", "ts", "rr_ms", "seq"));
        register("event",
                List.of("device_id", "ts", "kind", "payload_json", "synced"),
                List.of("device_id", "ts", "kind"));
        register("battery",
                List.of("device_id", "ts", "soc", "mv", "charging", "synced"),
                List.of("device_id", "ts"));
        register("spo2_sample",
                List.of("device_id", "ts", "red", "ir", "synced"),
                List.of("device_id", "ts"));
        register("skin_temp_sample",
                List.of("device_id", "ts", "raw", "synced", "aux1_raw", "aux2_raw"),
                List.of("device_id", "ts"));
        register("resp_sample",
                List.of("device_id", "ts", "raw", "synced"),
                List.of("device_id", "ts"));
        register("gravity_sample",
                List.of("device_id", "ts", "x", "y", "z", "synced", "dyn_accel"),
                List.of("device_id", "ts"));
        // `synced` deliberately absent: the iOS GRDB twin has no synced column on
        // these tables (drain is by ts watermark), so a registered-but-unsent
        // column would bind NULL into `synced INTEGER NOT NULL` and fail every
        // batch. Android's orphan synced value is simply dropped instead.
        register("step_sample",
                List.of("device_id", "ts", "counter", "activity_class"),
                List.of("device_id", "ts"));
        register("ppg_hr_sample",
                List.of("device_id", "ts", "bpm", "conf"),
                List.of("device_id", "ts"));
        register("sleep_state_sample",
                List.of("device_id", "ts", "state", "raw_byte"),
                List.of("device_id", "ts"));

        // Raw outbox
        register("raw_batch",
                List.of("batch_id", "device_id", "captured_at", "device_clock_ref",
                        "wall_clock_ref", "start_ts", "end_ts", "frame_count",
                        "byte_size", "frames_blob", "synced_at"),
                List.of("batch_id"));

        // Bookkeeping
        register("cursors",
                List.of("name", "value"),
                List.of("name"));

        // Metric caches
        register("sleep_session",
                List.of("device_id", "start_ts", "end_ts", "efficiency", "resting_hr",
                        "avg_hrv", "stages_json", "user_edited", "start_ts_adjusted",
                        "motion_json", "sleep_state_json", "staging_sparse"),
                List.of("device_id", "start_ts"));
        register("daily_metric",
                List.of("device_id", "day", "total_sleep_min", "efficiency", "deep_min",
                        "rem_min", "light_min", "disturbances", "resting_hr", "avg_hrv",
                        "recovery", "strain", "exercise_count", "spo2_pct", "skin_temp_dev_c",
                        "resp_rate_bpm", "steps", "active_kcal_est", "spo2_red", "spo2_ir",
                        "avg_sdnn", "skin_temp_c", "sleep_hr_only"),
                List.of("device_id", "day"));
        register("journal",
                List.of("device_id", "day", "question", "answered_yes", "notes", "numeric_value"),
                List.of("device_id", "day", "question"));
        register("workout",
                List.of("device_id", "start_ts", "end_ts", "sport", "source", "duration_s",
                        "energy_kcal", "avg_hr", "max_hr", "strain", "distance_m",
                        "zones_json", "notes", "route_polyline", "steps"),
                List.of("device_id", "start_ts", "sport"));
        register("apple_daily",
                List.of("device_id", "day", "steps", "active_kcal", "basal_kcal", "vo2max",
                        "avg_hr", "max_hr", "walking_hr", "weight_kg"),
                List.of("device_id", "day"));
        register("metric_series",
                List.of("device_id", "day", "key", "value"),
                List.of("device_id", "day", "key"));

        // Device registry (v15)
        register("paired_device",
                List.of("id", "brand", "model", "nickname", "peripheral_id",
                        "source_kind", "capabilities", "status", "added_at", "last_seen_at"),
                List.of("id"));
        register("day_ownership",
                List.of("day", "device_id", "locked"),
                List.of("day"));

        // Lab Book
        register("lab_marker",
                List.of("id", "device_id", "marker_key", "category", "day", "taken_at",
                        "value", "value_text", "unit", "source", "note", "reference_text"),
                List.of("id"));

        // Live Sessions
        register("live_session",
                List.of("device_id", "start_ts", "end_ts", "charge_at_start", "floor_bpm",
                        "ceiling_bpm", "in_band_sec", "below_sec", "above_sec",
                        "push_count", "ease_count", "hr_source"),
                List.of("device_id", "start_ts"));

        // Android-only tombstones
        register("dismissed_workout",
                List.of("device_id", "start_ts", "end_ts"),
                List.of("device_id", "start_ts"));
        register("dismissed_sleep",
                List.of("device_id", "start_ts", "end_ts", "management_visible"),
                List.of("device_id", "start_ts"));

        // PPG waveform (iOS v27 — WHOOP 5.0 v26 optical buffer)
        // burstIndex (iOS v39) + baseCode (iOS v44) added by V14 parity pass.
        register("ppg_waveform_sample",
                List.of("device_id", "ts", "samples", "burst_index", "base_code"),
                List.of("device_id", "ts"));

        // Apple Health hourly steps (iOS v38 / Android MIGRATION_30_31)
        register("apple_step_hour",
                List.of("device_id", "ts", "steps"),
                List.of("device_id", "ts"));

        // Coach conversation history (iOS v43 / Android MIGRATION_36_37, PRD-K2)
        register("coach_message",
                List.of("id", "role", "text", "provider", "created_at", "order_index"),
                List.of("id"));

        // Oura ring raw import (Swift-only — iOS users)
        register("oura_raw",
                List.of("device_id", "endpoint", "document_id", "day", "payload_json", "fetched_at"),
                List.of("device_id", "endpoint", "document_id"));

        // Score input provenance (iOS v29 / Android scoreInputProvenance)
        register("score_input_provenance",
                List.of("device_id", "day", "key", "source_id"),
                List.of("device_id", "day", "key"));

        // WHOOP 5/MG raw-IMU offload buffer (iOS v28 / Android rawImuSample, #423).
        // RETIRED on-device (iOS v41 / Room 34_35 — IMU moved to a file-backed
        // store). Kept in the registry so older app builds holding the table can
        // finish syncing; nothing new writes it.
        register("raw_imu_sample",
                List.of("device_id", "ts", "samples"),
                List.of("device_id", "ts"));

        // v18 auxiliary per-second fields (iOS v31 / Android v18AuxSample)
        register("v18_aux_sample",
                List.of("device_id", "ts", "fields"),
                List.of("device_id", "ts"));

        // Lift log — the in-app strength log (iOS v46 / Android MIGRATION_39_40).
        // Five id-keyed tables joined manually; archived/is_warmup are INTEGER
        // 0/1 like every other on-device flag column (no boolColumns entry).
        register("lift_exercise",
                List.of("id", "device_id", "name", "primary_muscle",
                        "secondary_muscles", "created_at", "last_used_ts"),
                List.of("id"));
        register("lift_program",
                List.of("id", "device_id", "name", "note", "created_at",
                        "updated_at", "archived"),
                List.of("id"));
        register("lift_program_item",
                List.of("id", "device_id", "program_id", "ord", "exercise",
                        "target_sets", "target_reps_low", "target_reps_high",
                        "target_rpe", "target_weight_kg", "rest_sec", "note"),
                List.of("id"));
        register("lift_session",
                List.of("id", "device_id", "start_ts", "end_ts", "sport",
                        "program_id", "program_name", "session_rpe", "note"),
                List.of("id"));
        register("lift_set",
                List.of("id", "device_id", "session_id", "ord", "exercise",
                        "primary_muscle", "secondary_muscles", "set_index",
                        "weight_kg", "reps", "rpe", "is_warmup", "start_ts",
                        "end_ts", "rest_sec", "note"),
                List.of("id"));

        // Flash-banked MG ECG record (iOS v48 / Android MIGRATION_41_42, #2847).
        // `sequence` is in the natural key — two R16 records can share a
        // strap-second at the start of a reading.
        register("ecg_waveform_sample",
                List.of("device_id", "ts", "sequence", "record"),
                List.of("device_id", "ts", "sequence"));

        // Weigh-in book (iOS v53 / Android MIGRATION_45_46, spec 031) — one row
        // per dated weigh-in; the lab_marker idiom (client id, mutable row).
        register("body_weight_entry",
                List.of("id", "device_id", "day", "taken_at", "weight_kg",
                        "source", "note", "water_mark"),
                List.of("id"));

        // Food log (iOS v54 / Android MIGRATION_46_47, spec 032) — one row per
        // thing the wearer ate; `day` is the pre-derived logical day.
        register("food_entry",
                List.of("id", "device_id", "logged_at", "day", "meal", "name",
                        "kcal", "protein_g", "carbs_g", "fat_g", "note",
                        "origin", "created_at", "updated_at"),
                List.of("id"));

        // Fasting windows (iOS v54 / Android MIGRATION_46_47, spec 032) — schema
        // only until the timer lands (spec C); rows are client id-keyed.
        register("fasting_window",
                List.of("id", "device_id", "start_ts", "end_ts",
                        "target_minutes", "meal_at", "end_asked", "created_ts"),
                List.of("id"));

        // Medication plan + materialized dose book (iOS v57 / Android
        // MIGRATION_49_50, spec 044). `enabled` is INTEGER 0/1 like
        // `end_asked`, not a PG boolean. Rows are client id-keyed;
        // `medication_dose` rows are deduped on device by
        // (medication_id, scheduled_for) — mirrored as a UNIQUE index in V25.
        register("medication",
                List.of("id", "device_id", "name", "dose_text",
                        "times_json", "weekdays_json", "start_day", "end_day",
                        "enabled", "created_at", "updated_at"),
                List.of("id"));
        register("medication_dose",
                List.of("id", "device_id", "medication_id", "scheduled_for",
                        "taken_at", "status", "created_ts"),
                List.of("id"));

        // BYTEA columns — arrive as base64 strings from JSON, must be decoded to byte[]
        blobColumns.add("raw_batch.frames_blob");
        blobColumns.add("ppg_waveform_sample.samples");
        blobColumns.add("raw_imu_sample.samples");
        blobColumns.add("v18_aux_sample.fields");
        blobColumns.add("ecg_waveform_sample.record");

        // BOOLEAN columns — on-device these are INTEGER 0/1, so uploads may carry
        // JSON numbers that PostgreSQL would reject in the upsert. Coerced in
        // SyncService.buildArgs.
        boolColumns.add("battery.charging");
        boolColumns.add("day_ownership.locked");
        boolColumns.add("journal.answered_yes");
        boolColumns.add("sleep_session.user_edited");
        boolColumns.add("dismissed_sleep.management_visible");
    }

    /** Returns true if the given table.column is a BYTEA column. */
    public boolean isBlobColumn(String table, String column) {
        return blobColumns.contains(table + "." + column);
    }

    /** Returns true if the given table.column is a BOOLEAN column. */
    public boolean isBoolColumn(String table, String column) {
        return boolColumns.contains(table + "." + column);
    }

    private void register(String name, List<String> columns, List<String> conflictColumns) {
        tables.put(name, new TableDescriptor(name, columns, conflictColumns));
    }

    public TableDescriptor get(String tableName) {
        TableDescriptor d = tables.get(tableName);
        if (d == null) {
            throw new IllegalArgumentException("Unknown table: " + tableName);
        }
        return d;
    }

    public Set<String> tableNames() {
        return Collections.unmodifiableSet(tables.keySet());
    }

    public record TableDescriptor(
            String name,
            List<String> columns,        // all data columns (excluding user_id and server_updated_at)
            List<String> conflictColumns  // natural-key columns (excluding user_id)
    ) {
        public int columnCount() {
            return columns.size();
        }
    }
}
