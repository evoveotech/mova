-- V17: email ownership verification for password-registered accounts.
--
-- Registration creates the account with email_verified_at NULL and issues a
-- verification code (6 digits) plus a link token in one outbound mail. Both
-- are stored as SHA-256 hashes — never in cleartext — are single-use, and
-- expire (see mova.verification.* config). Rows are invalidated when a newer
-- code is issued for the same account, so only the latest email's code works.
--
-- NULL email_verified_at on existing rows is honest: accounts created before
-- this migration never proved mailbox control; they can verify at any time.
-- OAuth-created accounts are marked verified at sign-in when the provider's
-- signed ID token asserts the email (AuthService.oauthLogin).
--
-- This is an auth bookkeeping table (like refresh_token): excluded from the
-- per-user RLS policies per ADR-016, reached only by the auth path.

ALTER TABLE user_account
    ADD COLUMN IF NOT EXISTS email_verified_at TIMESTAMPTZ;

COMMENT ON COLUMN user_account.email_verified_at IS 'When mailbox control was proven via verification code/link or OAuth provider-asserted email; NULL = unverified';

CREATE TABLE IF NOT EXISTS email_verification_token (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    code_hash   VARCHAR(64) NOT NULL,
    link_hash   VARCHAR(64) NOT NULL,
    expires_at  TIMESTAMPTZ NOT NULL,
    attempts    INTEGER NOT NULL DEFAULT 0,
    consumed_at TIMESTAMPTZ,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS ux_evt_link_hash
    ON email_verification_token(link_hash);

CREATE INDEX IF NOT EXISTS ix_evt_user_active
    ON email_verification_token(user_id)
    WHERE consumed_at IS NULL;

COMMENT ON TABLE email_verification_token IS 'Pending email-verification challenges; hashes only, single-use, superseded when a newer row is issued';
