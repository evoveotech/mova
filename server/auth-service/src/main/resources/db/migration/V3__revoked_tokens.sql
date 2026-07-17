-- ============================================================
-- V3: Token revocation — JTI blacklist for access tokens
-- ============================================================

CREATE TABLE revoked_tokens (
    jti             VARCHAR(64)  PRIMARY KEY,
    user_id         UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    revoked_at      TIMESTAMPTZ  NOT NULL DEFAULT now(),
    expires_at      TIMESTAMPTZ  NOT NULL
);

CREATE INDEX idx_revoked_tokens_user   ON revoked_tokens(user_id);
CREATE INDEX idx_revoked_tokens_expires ON revoked_tokens(expires_at);
