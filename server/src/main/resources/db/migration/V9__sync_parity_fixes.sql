-- V9: Field-level sync parity fixes from Data Completeness Audit

-- 1. ppg_waveform_sample — iOS v27 table missing from backend.
--    One row per (deviceId, ts), 24 i16 ADC samples packed into a BLOB.
--    Mirrors iOS Database.swift v27-ppg-waveform migration.
CREATE TABLE IF NOT EXISTS ppg_waveform_sample (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    device_id   VARCHAR(255) NOT NULL,
    ts          BIGINT NOT NULL,
    samples     BYTEA NOT NULL,
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now())::bigint),
    PRIMARY KEY (user_id, device_id, ts)
);

-- 2. rr_interval unique index including seq — the TableRegistry conflict target
--    is (user_id, device_id, ts, rr_ms, seq) but the V1 PK is only
--    (user_id, device_id, ts, rr_ms). Without a matching unique constraint,
--    ON CONFLICT (user_id, device_id, ts, rr_ms, seq) fails.
--    This unique index makes the conflict target valid.
CREATE UNIQUE INDEX IF NOT EXISTS idx_rr_interval_uq_dedup
    ON rr_interval (user_id, device_id, ts, rr_ms, seq);
