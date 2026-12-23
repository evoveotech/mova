-- ============================================================
-- V4: Password reset tokens
-- ============================================================

CREATE TABLE password_reset_tokens (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    token_hash      VARCHAR(512) NOT NULL,
    status          VARCHAR(20)  NOT NULL DEFAULT 'ACTIVE',
    expires_at      TIMESTAMPTZ  NOT NULL,
    used_at         TIMESTAMPTZ,
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT now()
);

CREATE INDEX idx_password_reset_user   ON password_reset_tokens(user_id);
CREATE INDEX idx_password_reset_hash   ON password_reset_tokens(token_hash);
CREATE INDEX idx_password_reset_status ON password_reset_tokens(status);
