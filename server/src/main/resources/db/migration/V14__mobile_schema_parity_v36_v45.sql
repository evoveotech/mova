-- V14: Schema parity with mobile app (iOS Database.swift v36-v45 / Android Room v30-v39)
--
-- Closes the drift that accumulated since the V10 parity pass:
--   • 3 new daily_metric columns  (v37 avgSdnn, v40 skinTempC, v42 sleepHrOnly)
--   • 2 new ppg_waveform_sample columns (v39 burstIndex, v44 baseCode)
--   • 2 new tables: apple_step_hour (v38 / Room 30_31), coach_message (v43 / Room 36_37)
--   • RLS tenant policies on the new tables (V13 pattern)
--   • materialized views recreated with the new tables
--
-- NOTE: raw_imu_sample was dropped on-device (iOS v41 / Room 34_35 — IMU moved to a
-- file-backed store). The server table and registry entry are KEPT so older app
-- builds that still hold the table can finish syncing; nothing new writes it.
--
-- All changes are ADDITIVE. No existing row is touched, no primary key is rebuilt.

-- ============================================================================
-- 0. RLS app role rename: noop_app -> mova_app (project rebrand)
-- ============================================================================
-- V13 created the app-facing role as `noop_app`. Databases that already applied
-- V13 need the rename; databases created fresh apply V13 unmodified (creating
-- `noop_app`) and then reach here, so both paths converge on `mova_app`.
-- `ALTER ROLE ... RENAME` preserves the role OID, so existing RLS policies and
-- grants follow automatically. On a DB where neither role exists yet (no V13),
-- the role is created here so the grants below never fail.

-- Roles are cluster-global, not per-database, so every combination can occur:
-- neither (pre-V13 DB), only noop_app (V13 applied pre-rename), only mova_app
-- (role created on a sibling DB / earlier deploy), or both. Handle all four:
-- rename when only noop_app exists; when both exist, give mova_app noop_app's
-- privileges via membership (safe across repeated runs and sibling databases).
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'mova_app') THEN
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'noop_app') THEN
            ALTER ROLE noop_app RENAME TO mova_app;
        ELSE
            CREATE ROLE mova_app NOLOGIN NOBYPASSRLS;
        END IF;
    ELSIF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'noop_app') THEN
        EXECUTE 'GRANT noop_app TO mova_app';
    END IF;
END;
$$;
GRANT USAGE ON SCHEMA public TO mova_app;

-- ============================================================================
-- 1. daily_metric — 3 columns added by iOS v37/v40/v42 (Android 31_32/33_34/35_36)
-- ============================================================================

-- v37 / Room 31_32: nightly 5-min SDNN index (broad-variability twin of avg_hrv=RMSSD).
ALTER TABLE daily_metric ADD COLUMN IF NOT EXISTS avg_sdnn DOUBLE PRECISION;

-- v40 / Room 33_34 (#1636): nightly ABSOLUTE skin temperature beside skin_temp_dev_c.
ALTER TABLE daily_metric ADD COLUMN IF NOT EXISTS skin_temp_c DOUBLE PRECISION;

-- v42 / Room 35_36 (#1801): 1 when every sleep session that day was staged from
-- heart rate alone. Stored as INTEGER 0/1 (mirrors staging_sparse — the mobile
-- column is INTEGER on Android and .boolean (INTEGER affinity) on iOS/GRDB).
ALTER TABLE daily_metric ADD COLUMN IF NOT EXISTS sleep_hr_only INTEGER;

-- ============================================================================
-- 2. ppg_waveform_sample — 2 columns added by iOS v39/v44 (Android 32_33/37_38)
-- ============================================================================

-- v39 / Room 32_33 (#979): the v26 per-burst counter beside the waveform it segments.
ALTER TABLE ppg_waveform_sample ADD COLUMN IF NOT EXISTS burst_index INTEGER;

-- v44 / Room 37_38 (#2019): the optical window's ABSOLUTE base ADC code beside its
-- 24 deltas. NULL on old rows — a delta series cannot be inverted without the base.
ALTER TABLE ppg_waveform_sample ADD COLUMN IF NOT EXISTS base_code INTEGER;

-- ============================================================================
-- 3. apple_step_hour — NEW TABLE (iOS v38 / Android MIGRATION_30_31)
-- ============================================================================
-- Hourly Apple Health step counts. apple_daily.steps flattens a whole day to one
-- total, so a dead/absent phone for part of a day is invisible; this per-hour
-- table records exactly which hours had a recording. `ts` is the hour-bucket
-- start (unix seconds). The HealthKit import that fills it is iOS-only; Android
-- carries the table for .movabak byte-parity.
CREATE TABLE IF NOT EXISTS apple_step_hour (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id   VARCHAR(255) NOT NULL,     -- "apple-health"
    ts          BIGINT NOT NULL,           -- hour-start unix seconds
    steps       INTEGER NOT NULL,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, ts)
);

-- ============================================================================
-- 4. coach_message — NEW TABLE (iOS v43 / Android MIGRATION_36_37, PRD-K2)
-- ============================================================================
-- Persisted Coach conversation history. One row per chat turn; order_index is a
-- monotonic counter (not created_at, which two streamed turns can share).
-- Deliberately NOT in the .movabak backup whitelist; carried here so an opt-in
-- sync client can preserve the conversation across devices.
CREATE TABLE IF NOT EXISTS coach_message (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    id          VARCHAR(255) NOT NULL,
    role        VARCHAR(50)  NOT NULL,     -- 'user' | 'assistant'
    text        TEXT NOT NULL,
    provider    VARCHAR(255) NOT NULL,
    created_at  BIGINT NOT NULL,
    order_index BIGINT NOT NULL,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, id)
);

-- ============================================================================
-- 5. Pull indexes — every pull is WHERE user_id = ? AND server_updated_at > ?
--    ORDER BY server_updated_at. V2 added (user_id, server_updated_at) indexes
--    for the V1 tables only; tables added by V4/V9/V10 (and this migration)
--    were missing them and would seq-scan on pull.
-- ============================================================================

CREATE INDEX IF NOT EXISTS idx_oura_raw_user_updated            ON oura_raw (user_id, server_updated_at);
CREATE INDEX IF NOT EXISTS idx_ppg_waveform_user_updated         ON ppg_waveform_sample (user_id, server_updated_at);
CREATE INDEX IF NOT EXISTS idx_score_provenance_user_updated    ON score_input_provenance (user_id, server_updated_at);
CREATE INDEX IF NOT EXISTS idx_raw_imu_user_updated             ON raw_imu_sample (user_id, server_updated_at);
CREATE INDEX IF NOT EXISTS idx_v18_aux_user_updated             ON v18_aux_sample (user_id, server_updated_at);
CREATE INDEX IF NOT EXISTS idx_apple_step_hour_user_updated     ON apple_step_hour (user_id, server_updated_at);
CREATE INDEX IF NOT EXISTS idx_coach_message_user_updated       ON coach_message (user_id, server_updated_at);

-- ============================================================================
-- 6. Row-level security on the new tables (V13 pattern, ADR-016)
-- ============================================================================

ALTER TABLE apple_step_hour ENABLE ROW LEVEL SECURITY;
ALTER TABLE apple_step_hour FORCE ROW LEVEL SECURITY;
CREATE POLICY apple_step_hour_tenant_isolation ON apple_step_hour
    FOR ALL
    USING (user_id = app_current_user_id())
    WITH CHECK (user_id = app_current_user_id());
GRANT SELECT, INSERT, UPDATE, DELETE ON apple_step_hour TO mova_app;

ALTER TABLE coach_message ENABLE ROW LEVEL SECURITY;
ALTER TABLE coach_message FORCE ROW LEVEL SECURITY;
CREATE POLICY coach_message_tenant_isolation ON coach_message
    FOR ALL
    USING (user_id = app_current_user_id())
    WITH CHECK (user_id = app_current_user_id());
GRANT SELECT, INSERT, UPDATE, DELETE ON coach_message TO mova_app;

-- ============================================================================
-- 6. Refresh materialized views to include the new tables (V10 pattern)
-- ============================================================================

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
    SELECT user_id, COUNT(*) AS row_count FROM apple_step_hour      GROUP BY user_id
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
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM coach_message        GROUP BY user_id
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
    SELECT 'apple_step_hour',          COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM apple_step_hour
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
    UNION ALL
    SELECT 'coach_message',            COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM coach_message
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
