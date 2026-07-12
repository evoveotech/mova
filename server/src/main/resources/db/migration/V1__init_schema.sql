-- ============================================================================
-- NOOP Cloud — Initial schema (V1)
-- Mirrors the on-device SQLite/Room schema (Database.swift v1..v23 +
-- Android Entities.kt) with a user_id column added to every data table for
-- multi-tenant isolation. All timestamps are unix seconds (BIGINT) matching
-- the on-device convention. server_updated_at is the server-side epoch
-- milliseconds used for incremental pull sync.
-- ============================================================================

-- == Auth tables ==

CREATE TABLE user_account (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email           VARCHAR(255) UNIQUE NOT NULL,
    password_hash   VARCHAR(255),          -- NULL for OAuth-only accounts
    display_name    VARCHAR(255),
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE oauth_connection (
    id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id          UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    provider         VARCHAR(50) NOT NULL,   -- 'google' | 'apple'
    provider_user_id VARCHAR(255) NOT NULL,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (provider, provider_user_id)
);

CREATE TABLE refresh_token (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    token_hash      VARCHAR(255) NOT NULL,
    expires_at      TIMESTAMPTZ NOT NULL,
    revoked         BOOLEAN NOT NULL DEFAULT false,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- == Device registry (v1) ==

CREATE TABLE device (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    id          VARCHAR(255) NOT NULL,
    mac         VARCHAR(255),
    name        VARCHAR(255),
    first_seen  BIGINT,
    last_seen   BIGINT,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, id)
);

-- == Decoded streams (durable) ==

CREATE TABLE hr_sample (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id   VARCHAR(255) NOT NULL,
    ts          BIGINT NOT NULL,
    bpm         INTEGER NOT NULL,
    synced      INTEGER NOT NULL DEFAULT 0,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, ts)
);

CREATE TABLE rr_interval (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id   VARCHAR(255) NOT NULL,
    ts          BIGINT NOT NULL,
    rr_ms       INTEGER NOT NULL,
    synced      INTEGER NOT NULL DEFAULT 0,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, ts, rr_ms)
);

CREATE TABLE event (
    user_id       UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id     VARCHAR(255) NOT NULL,
    ts            BIGINT NOT NULL,
    kind          VARCHAR(255) NOT NULL,
    payload_json  TEXT NOT NULL,
    synced        INTEGER NOT NULL DEFAULT 0,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, ts, kind)
);

CREATE TABLE battery (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id   VARCHAR(255) NOT NULL,
    ts          BIGINT NOT NULL,
    soc         DOUBLE PRECISION,
    mv          INTEGER,
    charging    BOOLEAN,
    synced      INTEGER NOT NULL DEFAULT 0,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, ts)
);

-- Type-47 biometric streams (v3)

CREATE TABLE spo2_sample (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id   VARCHAR(255) NOT NULL,
    ts          BIGINT NOT NULL,
    red         INTEGER NOT NULL,
    ir          INTEGER NOT NULL,
    synced      INTEGER NOT NULL DEFAULT 0,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, ts)
);

CREATE TABLE skin_temp_sample (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id   VARCHAR(255) NOT NULL,
    ts          BIGINT NOT NULL,
    raw         INTEGER NOT NULL,
    synced      INTEGER NOT NULL DEFAULT 0,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, ts)
);

CREATE TABLE resp_sample (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id   VARCHAR(255) NOT NULL,
    ts          BIGINT NOT NULL,
    raw         INTEGER NOT NULL,
    synced      INTEGER NOT NULL DEFAULT 0,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, ts)
);

CREATE TABLE gravity_sample (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id   VARCHAR(255) NOT NULL,
    ts          BIGINT NOT NULL,
    x           DOUBLE PRECISION NOT NULL,
    y           DOUBLE PRECISION NOT NULL,
    z           DOUBLE PRECISION NOT NULL,
    synced      INTEGER NOT NULL DEFAULT 0,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, ts)
);

-- WHOOP5 step / motion counter (v10)

CREATE TABLE step_sample (
    user_id        UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id      VARCHAR(255) NOT NULL,
    ts             BIGINT NOT NULL,
    counter        INTEGER NOT NULL,
    activity_class INTEGER,
    synced         INTEGER NOT NULL DEFAULT 0,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, ts)
);

-- PPG-derived HR (v12, WHOOP 5.0 v26 optical)

CREATE TABLE ppg_hr_sample (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id   VARCHAR(255) NOT NULL,
    ts          BIGINT NOT NULL,
    bpm         DOUBLE PRECISION NOT NULL,
    conf        DOUBLE PRECISION NOT NULL,
    synced      INTEGER NOT NULL DEFAULT 0,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, ts)
);

-- Band sleep-state sample (v21)

CREATE TABLE sleep_state_sample (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id   VARCHAR(255) NOT NULL,
    ts          BIGINT NOT NULL,
    state       INTEGER NOT NULL,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, ts)
);

-- == Raw outbox (transient, prunable) ==

CREATE TABLE raw_batch (
    user_id         UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    batch_id        VARCHAR(255) NOT NULL,
    device_id       VARCHAR(255) NOT NULL,
    captured_at     BIGINT NOT NULL,
    device_clock_ref BIGINT NOT NULL,
    wall_clock_ref  BIGINT NOT NULL,
    start_ts        BIGINT NOT NULL,
    end_ts          BIGINT NOT NULL,
    frame_count     INTEGER NOT NULL,
    byte_size       INTEGER NOT NULL,
    frames_blob     BYTEA NOT NULL,
    synced_at       BIGINT,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, batch_id)
);

-- == Bookkeeping ==

CREATE TABLE cursors (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    name        VARCHAR(255) NOT NULL,
    value       BIGINT,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, name)
);

-- == Metric caches ==

CREATE TABLE sleep_session (
    user_id           UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id         VARCHAR(255) NOT NULL,
    start_ts          BIGINT NOT NULL,
    end_ts            BIGINT NOT NULL,
    efficiency        DOUBLE PRECISION,
    resting_hr        INTEGER,
    avg_hrv           DOUBLE PRECISION,
    stages_json       TEXT,
    user_edited       BOOLEAN NOT NULL DEFAULT false,
    start_ts_adjusted BIGINT,
    motion_json       TEXT,
    sleep_state_json  TEXT,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, start_ts)
);

CREATE TABLE daily_metric (
    user_id         UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id       VARCHAR(255) NOT NULL,
    day             VARCHAR(10) NOT NULL,
    total_sleep_min DOUBLE PRECISION,
    efficiency      DOUBLE PRECISION,
    deep_min        DOUBLE PRECISION,
    rem_min         DOUBLE PRECISION,
    light_min       DOUBLE PRECISION,
    disturbances    INTEGER,
    resting_hr      INTEGER,
    avg_hrv         DOUBLE PRECISION,
    recovery        DOUBLE PRECISION,
    strain          DOUBLE PRECISION,
    exercise_count  INTEGER,
    spo2_pct        DOUBLE PRECISION,
    skin_temp_dev_c DOUBLE PRECISION,
    resp_rate_bpm   DOUBLE PRECISION,
    steps           INTEGER,
    active_kcal_est DOUBLE PRECISION,
    spo2_red        INTEGER,
    spo2_ir         INTEGER,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, day)
);

CREATE TABLE journal (
    user_id        UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id      VARCHAR(255) NOT NULL,
    day            VARCHAR(10) NOT NULL,
    question       TEXT NOT NULL,
    answered_yes   BOOLEAN NOT NULL,
    notes          TEXT,
    numeric_value  DOUBLE PRECISION,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, day, question)
);

CREATE TABLE workout (
    user_id       UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id     VARCHAR(255) NOT NULL,
    start_ts      BIGINT NOT NULL,
    end_ts        BIGINT NOT NULL,
    sport         VARCHAR(255) NOT NULL,
    source        VARCHAR(255) NOT NULL,
    duration_s    DOUBLE PRECISION,
    energy_kcal   DOUBLE PRECISION,
    avg_hr        INTEGER,
    max_hr        INTEGER,
    strain        DOUBLE PRECISION,
    distance_m    DOUBLE PRECISION,
    zones_json    TEXT,
    notes         TEXT,
    route_polyline TEXT,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, start_ts, sport)
);

CREATE TABLE apple_daily (
    user_id      UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id    VARCHAR(255) NOT NULL,
    day          VARCHAR(10) NOT NULL,
    steps        INTEGER,
    active_kcal  DOUBLE PRECISION,
    basal_kcal   DOUBLE PRECISION,
    vo2max       DOUBLE PRECISION,
    avg_hr       INTEGER,
    max_hr       INTEGER,
    walking_hr   INTEGER,
    weight_kg    DOUBLE PRECISION,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, day)
);

CREATE TABLE metric_series (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id   VARCHAR(255) NOT NULL,
    day         VARCHAR(10) NOT NULL,
    key         VARCHAR(255) NOT NULL,
    value       DOUBLE PRECISION NOT NULL,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, day, key)
);

CREATE INDEX idx_metric_series_user_device_key_day
    ON metric_series (user_id, device_id, key, day);

-- == Device registry (v15) ==

CREATE TABLE paired_device (
    user_id       UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    id            VARCHAR(255) NOT NULL,
    brand         VARCHAR(255) NOT NULL,
    model         VARCHAR(255) NOT NULL,
    nickname      VARCHAR(255),
    peripheral_id VARCHAR(255),
    source_kind   VARCHAR(255) NOT NULL,
    capabilities  TEXT NOT NULL,
    status        VARCHAR(50) NOT NULL,
    added_at      BIGINT NOT NULL,
    last_seen_at  BIGINT NOT NULL,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, id)
);

CREATE TABLE day_ownership (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    day         VARCHAR(10) NOT NULL,
    device_id   VARCHAR(255) NOT NULL,
    locked      BOOLEAN NOT NULL DEFAULT false,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, day)
);

-- == Lab Book (v17) ==

CREATE TABLE lab_marker (
    user_id        UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    id             VARCHAR(255) NOT NULL,
    device_id      VARCHAR(255) NOT NULL,
    marker_key     VARCHAR(255) NOT NULL,
    category       VARCHAR(255) NOT NULL,
    day            VARCHAR(10) NOT NULL,
    taken_at       BIGINT NOT NULL,
    value          DOUBLE PRECISION,
    value_text     TEXT,
    unit           VARCHAR(255) NOT NULL,
    source         VARCHAR(255) NOT NULL,
    note           TEXT,
    reference_text TEXT,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, id)
);

CREATE UNIQUE INDEX idx_lab_marker_natural
    ON lab_marker (user_id, device_id, marker_key, taken_at, source);
CREATE INDEX idx_lab_marker_device_marker_taken_at
    ON lab_marker (user_id, device_id, marker_key, taken_at);
CREATE INDEX idx_lab_marker_device_category
    ON lab_marker (user_id, device_id, category);

-- == Live Sessions (v22) ==

CREATE TABLE live_session (
    user_id        UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id      VARCHAR(255) NOT NULL,
    start_ts       BIGINT NOT NULL,
    end_ts         BIGINT,
    charge_at_start DOUBLE PRECISION,
    floor_bpm      DOUBLE PRECISION NOT NULL,
    ceiling_bpm    DOUBLE PRECISION NOT NULL,
    in_band_sec    DOUBLE PRECISION NOT NULL DEFAULT 0,
    below_sec      DOUBLE PRECISION NOT NULL DEFAULT 0,
    above_sec      DOUBLE PRECISION NOT NULL DEFAULT 0,
    push_count     INTEGER NOT NULL DEFAULT 0,
    ease_count     INTEGER NOT NULL DEFAULT 0,
    hr_source      VARCHAR(255) NOT NULL,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, start_ts)
);

-- == Android-only tombstone tables ==

CREATE TABLE dismissed_workout (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id   VARCHAR(255) NOT NULL,
    start_ts    BIGINT NOT NULL,
    end_ts      BIGINT NOT NULL,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, start_ts)
);

CREATE TABLE dismissed_sleep (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id   VARCHAR(255) NOT NULL,
    start_ts    BIGINT NOT NULL,
    end_ts      BIGINT NOT NULL,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, start_ts)
);

-- == Sync cursors (per-user, per-table highwater for pull sync) ==

CREATE TABLE sync_cursor (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    table_name  VARCHAR(100) NOT NULL,
    last_pull_updated_at BIGINT NOT NULL DEFAULT 0,
    PRIMARY KEY (user_id, table_name)
);
