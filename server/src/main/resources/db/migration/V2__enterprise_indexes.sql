-- ============================================================================
-- V2: Enterprise scaling — partitioning + indexes for 1M users
-- ============================================================================

-- == Additional indexes for sync pull queries ==
-- Every pull query is: WHERE user_id = ? AND server_updated_at > ? ORDER BY server_updated_at
-- The PK indexes (user_id, ...) don't help with server_updated_at ordering.
-- Add a composite index on (user_id, server_updated_at) for every data table.

CREATE INDEX idx_device_user_updated ON device (user_id, server_updated_at);
CREATE INDEX idx_hr_sample_user_updated ON hr_sample (user_id, server_updated_at);
CREATE INDEX idx_rr_interval_user_updated ON rr_interval (user_id, server_updated_at);
CREATE INDEX idx_event_user_updated ON event (user_id, server_updated_at);
CREATE INDEX idx_battery_user_updated ON battery (user_id, server_updated_at);
CREATE INDEX idx_spo2_sample_user_updated ON spo2_sample (user_id, server_updated_at);
CREATE INDEX idx_skin_temp_sample_user_updated ON skin_temp_sample (user_id, server_updated_at);
CREATE INDEX idx_resp_sample_user_updated ON resp_sample (user_id, server_updated_at);
CREATE INDEX idx_gravity_sample_user_updated ON gravity_sample (user_id, server_updated_at);
CREATE INDEX idx_step_sample_user_updated ON step_sample (user_id, server_updated_at);
CREATE INDEX idx_ppg_hr_sample_user_updated ON ppg_hr_sample (user_id, server_updated_at);
CREATE INDEX idx_sleep_state_sample_user_updated ON sleep_state_sample (user_id, server_updated_at);
CREATE INDEX idx_raw_batch_user_updated ON raw_batch (user_id, server_updated_at);
CREATE INDEX idx_cursors_user_updated ON cursors (user_id, server_updated_at);
CREATE INDEX idx_sleep_session_user_updated ON sleep_session (user_id, server_updated_at);
CREATE INDEX idx_daily_metric_user_updated ON daily_metric (user_id, server_updated_at);
CREATE INDEX idx_journal_user_updated ON journal (user_id, server_updated_at);
CREATE INDEX idx_workout_user_updated ON workout (user_id, server_updated_at);
CREATE INDEX idx_apple_daily_user_updated ON apple_daily (user_id, server_updated_at);
CREATE INDEX idx_metric_series_user_updated ON metric_series (user_id, server_updated_at);
CREATE INDEX idx_paired_device_user_updated ON paired_device (user_id, server_updated_at);
CREATE INDEX idx_day_ownership_user_updated ON day_ownership (user_id, server_updated_at);
CREATE INDEX idx_lab_marker_user_updated ON lab_marker (user_id, server_updated_at);
CREATE INDEX idx_live_session_user_updated ON live_session (user_id, server_updated_at);
CREATE INDEX idx_dismissed_workout_user_updated ON dismissed_workout (user_id, server_updated_at);
CREATE INDEX idx_dismissed_sleep_user_updated ON dismissed_sleep (user_id, server_updated_at);

-- == Time-range indexes for decoded stream pull queries ==
-- Common pull pattern: WHERE user_id = ? AND device_id = ? AND ts >= ? AND ts <= ?
CREATE INDEX idx_hr_sample_user_device_ts ON hr_sample (user_id, device_id, ts);
CREATE INDEX idx_rr_interval_user_device_ts ON rr_interval (user_id, device_id, ts);
CREATE INDEX idx_event_user_device_ts ON event (user_id, device_id, ts);
CREATE INDEX idx_battery_user_device_ts ON battery (user_id, device_id, ts);
CREATE INDEX idx_spo2_sample_user_device_ts ON spo2_sample (user_id, device_id, ts);
CREATE INDEX idx_skin_temp_sample_user_device_ts ON skin_temp_sample (user_id, device_id, ts);
CREATE INDEX idx_resp_sample_user_device_ts ON resp_sample (user_id, device_id, ts);
CREATE INDEX idx_gravity_sample_user_device_ts ON gravity_sample (user_id, device_id, ts);
CREATE INDEX idx_step_sample_user_device_ts ON step_sample (user_id, device_id, ts);
CREATE INDEX idx_ppg_hr_sample_user_device_ts ON ppg_hr_sample (user_id, device_id, ts);
CREATE INDEX idx_sleep_state_sample_user_device_ts ON sleep_state_sample (user_id, device_id, ts);

-- == Daily metric day-range index ==
CREATE INDEX idx_daily_metric_user_device_day ON daily_metric (user_id, device_id, day);
CREATE INDEX idx_sleep_session_user_device_start ON sleep_session (user_id, device_id, start_ts);
CREATE INDEX idx_workout_user_device_start ON workout (user_id, device_id, start_ts);
CREATE INDEX idx_journal_user_device_day ON journal (user_id, device_id, day);
CREATE INDEX idx_apple_daily_user_device_day ON apple_daily (user_id, device_id, day);

-- == Refresh token cleanup index ==
CREATE INDEX idx_refresh_token_expires ON refresh_token (expires_at) WHERE revoked = false;

-- == Enable pg_stat_statements for query analysis (requires shared_preload_libraries) ==
-- This is a no-op if the extension isn't available; the DBA enables it in postgresql.conf.
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
