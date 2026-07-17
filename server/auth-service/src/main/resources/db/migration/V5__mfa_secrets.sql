-- ============================================================
-- V5: MFA secrets (TOTP)
-- ============================================================

CREATE TABLE mfa_secrets (
    user_id         UUID         PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    secret          VARCHAR(256) NOT NULL,
    enabled         BOOLEAN      NOT NULL DEFAULT false,
    enabled_at      TIMESTAMPTZ,
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT now()
);
