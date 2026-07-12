-- V4: Schema parity fixes — align backend with mobile app schemas
-- Adds missing columns and tables identified from Android Room + Swift GRDB diff

-- 1. rr_interval.seq — tiebreaker for equal R-R intervals at the same timestamp.
--    Both Android (v18) and Swift (v24) have this column. Required for HRV accuracy.
ALTER TABLE rr_interval ADD COLUMN IF NOT EXISTS seq INTEGER NOT NULL DEFAULT 0;

-- Update the primary key to include seq for proper deduplication
-- (the existing PK on (user_id, device_id, ts, rr_ms) stays; seq is a tiebreaker
--  for rows that share all four values — rare but possible with dense HRV data)
CREATE INDEX IF NOT EXISTS idx_rr_interval_user_device_ts_seq
    ON rr_interval (user_id, device_id, ts, seq);

-- 2. oura_raw — Swift-only table for Oura ring cloud import raw payload archival.
--    Android does not have this table (Oura is experimental/gated). We add it
--    to the backend so iOS users can sync their Oura raw imports.
CREATE TABLE IF NOT EXISTS oura_raw (
    user_id        UUID        NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id      VARCHAR(255) NOT NULL,
    endpoint       VARCHAR(255) NOT NULL,
    document_id    VARCHAR(255) NOT NULL,
    day            VARCHAR(20),
    payload_json   TEXT        NOT NULL,
    fetched_at     BIGINT      NOT NULL,
    server_updated_at BIGINT   NOT NULL DEFAULT (EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT,
    PRIMARY KEY (user_id, device_id, endpoint, document_id)
);

CREATE INDEX IF NOT EXISTS idx_oura_raw_device_endpoint_day
    ON oura_raw (user_id, device_id, endpoint, day);

-- 3. Update TableRegistry-compatible metadata: oura_raw is a syncable table.
--    (The Java TableRegistry is updated separately to include this table.)

-- 4. Add user_account columns for enterprise admin features (Phase 2).
--    These may already exist from V3; IF NOT EXISTS guards against re-application.
ALTER TABLE user_account ADD COLUMN IF NOT EXISTS status VARCHAR(20) NOT NULL DEFAULT 'ACTIVE';
ALTER TABLE user_account ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;
ALTER TABLE user_account ADD COLUMN IF NOT EXISTS suspended_at TIMESTAMPTZ;
ALTER TABLE user_account ADD COLUMN IF NOT EXISTS suspended_reason TEXT;

-- Index for filtering active vs suspended vs deleted users at scale (1M users)
CREATE INDEX IF NOT EXISTS idx_user_account_status ON user_account (status);
CREATE INDEX IF NOT EXISTS idx_user_account_deleted_at ON user_account (deleted_at);
