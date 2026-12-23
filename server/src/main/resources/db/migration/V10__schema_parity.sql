-- V10: Full schema parity with mobile app (iOS Database.swift v29-v35 + Android Entities.kt)
--
-- Closes every gap identified by diffing the mobile entity schemas against V1..V9:
--   • 3 missing tables:  score_input_provenance, raw_imu_sample, v18_aux_sample
--   • 10 missing columns across 7 tables
--
-- All changes are ADDITIVE (ALTER TABLE ADD COLUMN / CREATE TABLE IF NOT EXISTS).
-- No existing row is touched, no primary key is rebuilt.

-- ============================================================================
-- 1. rr_interval — 3 columns added by iOS v30/v32/v35 (Android v24/v26/v29)
-- ============================================================================

-- v30 (#823): beat EMISSION order within its (device_id, ts) group.
-- Nullable INTEGER, NOT in the primary key. Pre-v30 rows stay NULL.
ALTER TABLE rr_interval ADD COLUMN IF NOT EXISTS ord INTEGER;

-- v32 (#1071): WHICH sensor channel measured the beat (Oura dual-channel fix).
-- Nullable INTEGER, NOT in the primary key. WHOOP rows are legitimately NULL forever.
ALTER TABLE rr_interval ADD COLUMN IF NOT EXISTS src_channel INTEGER;

-- v35 (#1073): 1 when this beat's ts is in the FUTURE (corrupt ring time); NULL otherwise.
-- Marked, never deleted; reads filter it out. Nullable INTEGER, NOT in the primary key.
ALTER TABLE rr_interval ADD COLUMN IF NOT EXISTS ts_suspect INTEGER;

-- ============================================================================
-- 2. skin_temp_sample — 2 auxiliary thermal channels (iOS v31 / Android v31)
-- ============================================================================
-- aux1_raw / aux2_raw: signed i16 whose °C = value/10 (DIFFERENT scale from `raw`'s /100).
-- Nullable INTEGER, no DEFAULT: old rows and WHOOP 4.0 records read back NULL.
ALTER TABLE skin_temp_sample ADD COLUMN IF NOT EXISTS aux1_raw INTEGER;
ALTER TABLE skin_temp_sample ADD COLUMN IF NOT EXISTS aux2_raw INTEGER;

-- ============================================================================
-- 3. gravity_sample — gravity-removed motion magnitude (iOS v31 / Android v31)
-- ============================================================================
-- dyn_accel: f32 g, the strap's dynamic_acceleration@41. Nullable, no DEFAULT.
ALTER TABLE gravity_sample ADD COLUMN IF NOT EXISTS dyn_accel DOUBLE PRECISION;

-- ============================================================================
-- 4. sleep_state_sample — raw @81 flag byte, all 8 bits (iOS v31 / Android v31)
-- ============================================================================
-- raw_byte: the WHOLE byte; `state` stays (raw_byte >> 4) & 3. Nullable, no DEFAULT.
ALTER TABLE sleep_state_sample ADD COLUMN IF NOT EXISTS raw_byte INTEGER;

-- ============================================================================
-- 5. workout — per-session step count (iOS v33 / Android v27, #1058)
-- ============================================================================
-- steps: per-session step count for activity-file foot sports; NULL otherwise.
-- The day's step total is recomputed as SUM over that day's sessions.
ALTER TABLE workout ADD COLUMN IF NOT EXISTS steps INTEGER;

-- ============================================================================
-- 6. sleep_session — sparse-motion staging flag (iOS v34 / Android MIGRATION_27_28)
-- ============================================================================
-- staging_sparse: 0/1 flag recording that a night was staged on SPARSE motion coverage,
-- so the Sleep tab can caption "sleep may be incomplete". Nullable INTEGER (0/1).
ALTER TABLE sleep_session ADD COLUMN IF NOT EXISTS staging_sparse INTEGER;

-- ============================================================================
-- 7. dismissed_sleep — management visibility flag (Android MIGRATION_21_22, #515)
-- ============================================================================
-- management_visible: controls only whether the Android Sleep screen offers this marker
-- for recomputation. Hiding a row must never weaken the tombstone's suppression of
-- re-detection. Defaults to TRUE for existing rows.
ALTER TABLE dismissed_sleep ADD COLUMN IF NOT EXISTS management_visible BOOLEAN NOT NULL DEFAULT true;

-- ============================================================================
-- 8. score_input_provenance — NEW TABLE (iOS v29 / Android scoreInputProvenance)
-- ============================================================================
-- Provider provenance for one NOOP-computed score. Separate from day_ownership:
-- ownership controls raw-input resolution; this records the source actually used
-- for a persisted metric. Natural key (device_id, day, key).
CREATE TABLE IF NOT EXISTS score_input_provenance (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id   VARCHAR(255) NOT NULL,
    day         VARCHAR(20)  NOT NULL,   -- yyyy-MM-dd
    key         VARCHAR(255) NOT NULL,
    source_id   VARCHAR(255) NOT NULL,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, day, key)
);

CREATE INDEX IF NOT EXISTS idx_score_input_provenance_source
    ON score_input_provenance (user_id, source_id);

-- ============================================================================
-- 9. raw_imu_sample — NEW TABLE (iOS v28 / Android rawImuSample, #423)
-- ============================================================================
-- WHOOP 5/MG 100Hz 6-axis raw-IMU offload buffer. `samples` is a packed
-- little-endian i16 BLOB (1200 bytes: ax,ay,az,gx,gy,gz ×100). Natural key
-- (device_id, ts) = one row per strap-second. CAPPED retention on-device.
CREATE TABLE IF NOT EXISTS raw_imu_sample (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id   VARCHAR(255) NOT NULL,
    ts          BIGINT NOT NULL,
    samples     BYTEA NOT NULL,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, ts)
);

-- ============================================================================
-- 10. v18_aux_sample — NEW TABLE (iOS v31 / Android v18AuxSample)
-- ============================================================================
-- Every remaining 5/MG v18 per-second field the decoder produces and the extractor
-- used to DROP. `fields` is a compact BLOB of the fifteen leftover slots.
-- Its OWN table because no existing per-second table is guaranteed present.
-- CAPPED retention on-device. INSTRUMENTATION ONLY: nothing reads these rows yet.
CREATE TABLE IF NOT EXISTS v18_aux_sample (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id   VARCHAR(255) NOT NULL,
    ts          BIGINT NOT NULL,
    fields      BYTEA NOT NULL,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, ts)
);

-- ============================================================================
-- 11. Refresh materialized views to include new tables
-- ============================================================================
-- user_data_stats and global_table_stats (V3) don't include the new tables
-- added by V4 (oura_raw), V9 (ppg_waveform_sample), and V10 (this migration).
-- Drop and recreate them with the full table list.

DROP MATERIALIZED VIEW IF EXISTS storage_growth;
DROP MATERIALIZED VIEW IF EXISTS user_data_stats;
DROP MATERIALIZED VIEW IF EXISTS global_table_stats;

CREATE MATERIALIZED VIEW user_data_stats AS
SELECT user_id,
       SUM(row_count)    AS total_rows,
       COUNT(*) FILTER (WHERE row_count > 0) AS tables_used
FROM (
    SELECT user_id, COUNT(*) AS row_count FROM device              GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM paired_device        GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM day_ownership        GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM hr_sample            GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM rr_interval          GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM event                GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM battery              GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM spo2_sample          GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM skin_temp_sample     GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM resp_sample          GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM gravity_sample       GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM step_sample          GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM ppg_hr_sample        GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM sleep_state_sample   GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM raw_batch            GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM cursors              GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM sleep_session        GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM daily_metric         GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM journal              GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM workout              GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM apple_daily          GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM metric_series        GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM lab_marker           GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM live_session         GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM dismissed_workout    GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM dismissed_sleep      GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM oura_raw             GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM ppg_waveform_sample  GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM score_input_provenance GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM raw_imu_sample       GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM v18_aux_sample       GROUP BY user_id
) t
GROUP BY user_id;

CREATE UNIQUE INDEX idx_user_data_stats_user ON user_data_stats(user_id);

CREATE MATERIALIZED VIEW global_table_stats AS
SELECT * FROM (
    SELECT 'device'                   AS table_name, COUNT(*) AS row_count, COALESCE(MAX(server_updated_at), 0) AS last_updated FROM device
    UNION ALL
    SELECT 'paired_device',            COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM paired_device
    UNION ALL
    SELECT 'day_ownership',            COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM day_ownership
    UNION ALL
    SELECT 'hr_sample',                COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM hr_sample
    UNION ALL
    SELECT 'rr_interval',              COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM rr_interval
    UNION ALL
    SELECT 'event',                    COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM event
    UNION ALL
    SELECT 'battery',                  COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM battery
    UNION ALL
    SELECT 'spo2_sample',              COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM spo2_sample
    UNION ALL
    SELECT 'skin_temp_sample',         COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM skin_temp_sample
    UNION ALL
    SELECT 'resp_sample',              COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM resp_sample
    UNION ALL
    SELECT 'gravity_sample',           COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM gravity_sample
    UNION ALL
    SELECT 'step_sample',              COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM step_sample
    UNION ALL
    SELECT 'ppg_hr_sample',            COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM ppg_hr_sample
    UNION ALL
    SELECT 'sleep_state_sample',       COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM sleep_state_sample
    UNION ALL
    SELECT 'raw_batch',                COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM raw_batch
    UNION ALL
    SELECT 'cursors',                  COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM cursors
    UNION ALL
    SELECT 'sleep_session',            COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM sleep_session
    UNION ALL
    SELECT 'daily_metric',             COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM daily_metric
    UNION ALL
    SELECT 'journal',                  COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM journal
    UNION ALL
    SELECT 'workout',                  COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM workout
    UNION ALL
    SELECT 'apple_daily',              COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM apple_daily
    UNION ALL
    SELECT 'metric_series',            COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM metric_series
    UNION ALL
    SELECT 'lab_marker',               COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM lab_marker
    UNION ALL
    SELECT 'live_session',             COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM live_session
    UNION ALL
    SELECT 'dismissed_workout',        COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM dismissed_workout
    UNION ALL
    SELECT 'dismissed_sleep',          COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM dismissed_sleep
    UNION ALL
    SELECT 'oura_raw',                 COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM oura_raw
    UNION ALL
    SELECT 'ppg_waveform_sample',      COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM ppg_waveform_sample
    UNION ALL
    SELECT 'score_input_provenance',   COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM score_input_provenance
    UNION ALL
    SELECT 'raw_imu_sample',           COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM raw_imu_sample
    UNION ALL
    SELECT 'v18_aux_sample',           COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM v18_aux_sample
) t;

CREATE UNIQUE INDEX idx_global_table_stats_table ON global_table_stats(table_name);

-- Recreate storage_growth (V6) — depends on user_data_stats
CREATE MATERIALIZED VIEW storage_growth AS
SELECT user_id,
       total_rows,
       tables_used,
       (total_rows * 0.5) AS estimated_kb
FROM user_data_stats
ORDER BY total_rows DESC;

CREATE UNIQUE INDEX idx_storage_growth_user ON storage_growth(user_id);
