-- V20: Schema parity with mobile app (iOS Database.swift v53 / Android Room v46, spec 031)
--
--   • 1 new table: body_weight_entry — the weigh-in book. One row per dated
--     weigh-in the user recorded in MOVA; the daily `metric_series` projection
--     under device_id 'mova-weight' is written on-device, so this table is what
--     carries a weigh-in across devices and restores it on reinstall.
--   • Mobile-mirrored secondary indexes (lab_marker precedent: user_id prepended).
--   • RLS tenant policy (V13 pattern).
--   • materialized views recreated with the new table.
--
-- All changes are ADDITIVE. No existing row is touched, no primary key is rebuilt.

-- ============================================================================
-- 1. body_weight_entry (iOS v53 / Android MIGRATION_45_46)
-- ============================================================================
-- `id` is the client-generated TEXT identifier (the lab_marker idiom) — it is the
-- sync dedup key, so an edit on either side lands on the same row. On-device the
-- natural key (device_id, taken_at, source) is UNIQUE and idempotent re-logs
-- REPLACE in place; mirrored here as a UNIQUE index. `source` is the weight's
-- origin token (manual | appleHealth | imported) and `water_mark` an optional
-- physiology flag recorded at log time (creatine_started, period, …) — stored
-- verbatim; nothing server-side interprets it.

CREATE TABLE IF NOT EXISTS body_weight_entry (
    user_id          UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    id               VARCHAR(255) NOT NULL,
    device_id        VARCHAR(255) NOT NULL,
    day              VARCHAR(10) NOT NULL,      -- yyyy-MM-dd (projection key)
    taken_at         BIGINT NOT NULL,           -- unix seconds; the precise instant
    weight_kg        DOUBLE PRECISION NOT NULL,
    source           VARCHAR(255) NOT NULL,
    note             TEXT,
    water_mark       VARCHAR(255),
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, id)
);
-- Mobile idx_bodyWeightEntry_natural — the re-log dedup key.
CREATE UNIQUE INDEX IF NOT EXISTS idx_body_weight_entry_natural
    ON body_weight_entry (user_id, device_id, taken_at, source);
-- Mobile idx_bodyWeightEntry_device_takenAt — "history, most recent first".
CREATE INDEX IF NOT EXISTS idx_body_weight_entry_device_taken_at
    ON body_weight_entry (user_id, device_id, taken_at);

-- ============================================================================
-- 2. Pull index — every pull is WHERE user_id = ? AND server_updated_at > ?
--    ORDER BY server_updated_at (V14 §5 pattern).
-- ============================================================================

CREATE INDEX IF NOT EXISTS idx_body_weight_entry_user_updated
    ON body_weight_entry (user_id, server_updated_at);

-- ============================================================================
-- 3. Row-level security (V13 pattern, ADR-016)
-- ============================================================================

DO $$
BEGIN
    EXECUTE 'ALTER TABLE body_weight_entry ENABLE ROW LEVEL SECURITY';
    EXECUTE 'ALTER TABLE body_weight_entry FORCE ROW LEVEL SECURITY';
    EXECUTE $f$
        CREATE POLICY body_weight_entry_tenant_isolation ON body_weight_entry
        FOR ALL
        USING (user_id = app_current_user_id())
        WITH CHECK (user_id = app_current_user_id())
    $f$;
    EXECUTE 'GRANT SELECT, INSERT, UPDATE, DELETE ON body_weight_entry TO mova_app';
END;
$$;

-- ============================================================================
-- 4. Refresh materialized views to include the new table (V10/V14/V15 pattern)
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
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM lift_exercise        GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM lift_program         GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM lift_program_item    GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM lift_session         GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM lift_set             GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM ecg_waveform_sample  GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM body_weight_entry   GROUP BY user_id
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
    UNION ALL
    SELECT 'lift_exercise',            COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM lift_exercise
    UNION ALL
    SELECT 'lift_program',             COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM lift_program
    UNION ALL
    SELECT 'lift_program_item',        COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM lift_program_item
    UNION ALL
    SELECT 'lift_session',             COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM lift_session
    UNION ALL
    SELECT 'lift_set',                 COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM lift_set
    UNION ALL
    SELECT 'ecg_waveform_sample',      COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM ecg_waveform_sample
    UNION ALL
    SELECT 'body_weight_entry',       COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM body_weight_entry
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
