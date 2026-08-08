-- V11: Fix rr_interval primary key to include seq.
--
-- V1 created the PK as (user_id, device_id, ts, rr_ms) — 3 business columns.
-- V4 added the seq column (tiebreaker for equal R-R intervals at the same ts).
-- V9 added a unique index on (user_id, device_id, ts, rr_ms, seq) to match the
-- TableRegistry conflict target, but did NOT update the PK.
--
-- This caused imports to fail: when two rows share (device_id, ts, rr_ms) but
-- differ in seq, the INSERT with ON CONFLICT (user_id, device_id, ts, rr_ms, seq)
-- violates the narrower PK first, before the ON CONFLICT can match.
--
-- The mobile apps (iOS GRDB + Android Room) both use (device_id, ts, rr_ms, seq)
-- as the primary key. This migration aligns the backend PK to match.

-- 1. Drop the V9 unique index (will be replaced by the new PK)
DROP INDEX IF EXISTS idx_rr_interval_uq_dedup;

-- 2. Drop the old PK (3 business columns)
ALTER TABLE rr_interval DROP CONSTRAINT rr_interval_pkey;

-- 3. Create the new PK (4 business columns — includes seq)
ALTER TABLE rr_interval ADD PRIMARY KEY (user_id, device_id, ts, rr_ms, seq);
