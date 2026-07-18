-- ============================================================================
-- V7: Per-user storage quotas — configurable row limits per user to prevent
--     abuse and manage storage costs. Enforced at upload time.
-- ============================================================================

-- Quota configuration table: one row per user. If no row exists, default quota applies.
CREATE TABLE user_quota (
    user_id         UUID PRIMARY KEY REFERENCES user_account(id) ON DELETE CASCADE,
    max_rows        BIGINT NOT NULL DEFAULT 100000,   -- default: 100K rows
    max_tables      INTEGER NOT NULL DEFAULT 27,       -- default: all tables
    enforced        BOOLEAN NOT NULL DEFAULT true,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Index for quick lookups
CREATE INDEX idx_user_quota_enforced ON user_quota(enforced) WHERE enforced = true;

-- Default quota setting (configurable via application.yml)
INSERT INTO user_quota (user_id, max_rows, max_tables, enforced)
SELECT id, 100000, 27, true FROM user_account
ON CONFLICT (user_id) DO NOTHING;
