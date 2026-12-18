-- V15: Schema parity with mobile app (iOS Database.swift v46-v48 / Android Room v39-v42)
--
-- Closes the drift that accumulated since the V14 parity pass:
--   • 5 new lift-log tables  (iOS v46 / Room 39_40): the in-app strength log —
--     saved programs and the sessions run from them.
--   • 1 new raw-waveform table (iOS v48 / Room 41_42, #2847): ecg_waveform_sample —
--     the flash-banked MG ECG record (type-47 / revision-16), kept whole.
--   • Mobile-mirrored secondary indexes (lab_marker precedent: user_id prepended).
--   • RLS tenant policies on the new tables (V13 pattern)
--   • materialized views recreated with the new tables
--
-- iOS v47 / Room 40_41 (#2371, WHOOP 5 500 ms fill beats) was DATA-only on-device
-- and carries no schema change, so there is nothing to mirror here.
--
-- All changes are ADDITIVE. No existing row is touched, no primary key is rebuilt.

-- ============================================================================
-- 1. Lift log (iOS v46 / Android MIGRATION_39_40)
-- ============================================================================
-- Five flat, device_id-keyed tables joined manually by id — the on-device schema
-- has no foreign keys and none are added here. A logged session still lands in
-- `workout` like any other; these rows hang beside it and carry the detail the
-- workout row cannot (individual sets). `id` is the client-generated TEXT
-- identifier (the lab_marker idiom). Booleans are INTEGER 0/1 (`archived`,
-- `is_warmup`) matching the on-device storage type — the same choice V14 made
-- for daily_metric.sleep_hr_only, so a pulled row round-trips byte-identically.

-- The user's own exercise vocabulary; one entry per name per device.
CREATE TABLE IF NOT EXISTS lift_exercise (
    user_id          UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    id               VARCHAR(255) NOT NULL,
    device_id        VARCHAR(255) NOT NULL,
    name             VARCHAR(255) NOT NULL,
    primary_muscle   VARCHAR(255),
    secondary_muscles TEXT,
    created_at       BIGINT NOT NULL,           -- unix seconds
    last_used_ts     BIGINT,                    -- unix seconds; recency for the picker
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, id)
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_lift_exercise_natural
    ON lift_exercise (user_id, device_id, name);

-- A saved program: "Upper A", "Lower A". Archived rather than deleted.
CREATE TABLE IF NOT EXISTS lift_program (
    user_id          UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    id               VARCHAR(255) NOT NULL,
    device_id        VARCHAR(255) NOT NULL,
    name             VARCHAR(255) NOT NULL,
    note             TEXT,
    created_at       BIGINT NOT NULL,           -- unix seconds
    updated_at       BIGINT NOT NULL,           -- unix seconds; drives most-recent-first
    archived         INTEGER NOT NULL DEFAULT 0, -- 0/1, hidden not deleted
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, id)
);
CREATE INDEX IF NOT EXISTS idx_lift_program_device_updated_at
    ON lift_program (user_id, device_id, updated_at);

-- One exercise line inside a program: the TARGETS. ord is the position in the
-- program and deliberately NOT unique (reorder mid-swap would collide).
CREATE TABLE IF NOT EXISTS lift_program_item (
    user_id          UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    id               VARCHAR(255) NOT NULL,
    device_id        VARCHAR(255) NOT NULL,
    program_id       VARCHAR(255) NOT NULL,
    ord              INTEGER NOT NULL,
    exercise         VARCHAR(255) NOT NULL,
    target_sets      INTEGER,
    target_reps_low  INTEGER,
    target_reps_high INTEGER,
    target_rpe       DOUBLE PRECISION,          -- 1-10, the user's own scale
    target_weight_kg DOUBLE PRECISION,          -- kilograms; display converts
    rest_sec         INTEGER,                   -- intended rest after each set
    note             TEXT,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, id)
);
CREATE INDEX IF NOT EXISTS idx_lift_program_item_device
    ON lift_program_item (user_id, device_id);
CREATE INDEX IF NOT EXISTS idx_lift_program_item_program_ord
    ON lift_program_item (user_id, program_id, ord);

-- One gym session. (device_id, start_ts, sport) is the workout table's natural
-- key, so this row and its `workout` row identify each other without a foreign
-- key — mirrored as a UNIQUE index (the mobile idx_liftSession_natural).
CREATE TABLE IF NOT EXISTS lift_session (
    user_id          UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    id               VARCHAR(255) NOT NULL,
    device_id        VARCHAR(255) NOT NULL,
    start_ts         BIGINT NOT NULL,           -- unix seconds; matches workout.start_ts
    end_ts           BIGINT,                    -- NULL while the session is running
    sport            VARCHAR(255) NOT NULL,     -- matches workout.sport
    program_id       VARCHAR(255),              -- NULL for a freehand session
    program_name     VARCHAR(255),              -- snapshot: renames never rewrite history
    session_rpe      DOUBLE PRECISION,          -- 0-10 Borg CR10; NULL = unrated
    note             TEXT,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, id)
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_lift_session_natural
    ON lift_session (user_id, device_id, start_ts, sport);

-- One set. ord is position within the whole session; set_index is 1-based
-- within its exercise. Muscles are snapshotted AS THEY WERE at log time.
CREATE TABLE IF NOT EXISTS lift_set (
    user_id          UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    id               VARCHAR(255) NOT NULL,
    device_id        VARCHAR(255) NOT NULL,
    session_id       VARCHAR(255) NOT NULL,
    ord              INTEGER NOT NULL,          -- order within the session
    exercise         VARCHAR(255) NOT NULL,
    primary_muscle   VARCHAR(255),
    secondary_muscles TEXT,
    set_index        INTEGER NOT NULL,          -- 1-based within the exercise
    weight_kg        DOUBLE PRECISION,          -- kilograms; display units convert
    reps             INTEGER,
    rpe              DOUBLE PRECISION,          -- 1-10 as rated by the user
    is_warmup        INTEGER NOT NULL DEFAULT 0, -- 0/1; warmups excluded from volume
    start_ts         BIGINT,                    -- when the set began (unix seconds)
    end_ts           BIGINT,                    -- when it ended
    rest_sec         INTEGER,                   -- rest ACTUALLY taken after this set
    note             TEXT,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, id)
);
-- "What did I lift for this exercise last time" — the read the feature exists for.
CREATE INDEX IF NOT EXISTS idx_lift_set_device_exercise
    ON lift_set (user_id, device_id, exercise);
CREATE INDEX IF NOT EXISTS idx_lift_set_session_ord
    ON lift_set (user_id, session_id, ord);

-- ============================================================================
-- 2. ecg_waveform_sample (iOS v48 / Android MIGRATION_41_42, #2847)
-- ============================================================================
-- One flash-banked MG ECG record (type 47, data revision 16), kept whole.
-- `record` is the record's INNER bytes verbatim (BYTEA, base64 on the wire like
-- the other blob columns) — 18-bit samples fit no integer blob and
-- Whoop5Ecg.parseR16 is already the pinned reader on both platforms.
--
-- `sequence` is the strap's own record index, lifted out of `record` so a
-- reading can be ordered and gap-checked in SQL. It is part of the PRIMARY KEY
-- — unlike every per-second stream beside it — because two R16 records can be
-- stamped inside one strap-second at the start of a reading; keyed on the
-- second alone the second record would drop silently on conflict.
--
-- `record` is a biometric payload: the TableRegistry registers it as a blob
-- column so the sync path base64-decodes it on upload and envelope-encrypts it
-- with the user's DEK at rest (ADR-015), same as ppg_waveform_sample.samples.
CREATE TABLE IF NOT EXISTS ecg_waveform_sample (
    user_id          UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id        VARCHAR(255) NOT NULL,
    ts               BIGINT NOT NULL,
    sequence         BIGINT NOT NULL,
    record           BYTEA NOT NULL,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, ts, sequence)
);

-- ============================================================================
-- 3. Pull indexes — every pull is WHERE user_id = ? AND server_updated_at > ?
--    ORDER BY server_updated_at (V14 §5 pattern).
-- ============================================================================

CREATE INDEX IF NOT EXISTS idx_lift_exercise_user_updated      ON lift_exercise (user_id, server_updated_at);
CREATE INDEX IF NOT EXISTS idx_lift_program_user_updated       ON lift_program (user_id, server_updated_at);
CREATE INDEX IF NOT EXISTS idx_lift_program_item_user_updated  ON lift_program_item (user_id, server_updated_at);
CREATE INDEX IF NOT EXISTS idx_lift_session_user_updated       ON lift_session (user_id, server_updated_at);
CREATE INDEX IF NOT EXISTS idx_lift_set_user_updated           ON lift_set (user_id, server_updated_at);
CREATE INDEX IF NOT EXISTS idx_ecg_waveform_user_updated       ON ecg_waveform_sample (user_id, server_updated_at);

-- ============================================================================
-- 4. Row-level security on the new tables (V13 pattern, ADR-016)
-- ============================================================================

DO $$
DECLARE
    t TEXT;
    new_tables TEXT[] := ARRAY[
        'lift_exercise', 'lift_program', 'lift_program_item',
        'lift_session', 'lift_set', 'ecg_waveform_sample'
    ];
BEGIN
    FOREACH t IN ARRAY new_tables LOOP
        EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
        EXECUTE format('ALTER TABLE %I FORCE ROW LEVEL SECURITY', t);
        EXECUTE format($f$
            CREATE POLICY %1$I_tenant_isolation ON %1$I
            FOR ALL
            USING (user_id = app_current_user_id())
            WITH CHECK (user_id = app_current_user_id())
        $f$, t);
        EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON %I TO mova_app', t);
    END LOOP;
END;
$$;

-- ============================================================================
-- 5. Refresh materialized views to include the new tables (V10/V14 pattern)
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
