-- V16: legal consent record on user_account (GDPR Art 9(2)(a) + Art 7)
--
-- The hosted backend stores special-category biometric data, so account
-- creation must record WHICH texts the user accepted (terms version, privacy
-- policy version), the minimum-age attestation, and when — a server-side
-- consent receipt, not just a client flag. Registration and OAuth account
-- creation both require these fields; existing-account OAuth sign-in does not.
--
-- Nullable on existing rows: accounts created before this migration have no
-- recorded consent; they must re-accept (the apps re-prompt on terms-version
-- change) before their consent can be relied on.

ALTER TABLE user_account
    ADD COLUMN IF NOT EXISTS terms_version   VARCHAR(32),
    ADD COLUMN IF NOT EXISTS privacy_version VARCHAR(32),
    ADD COLUMN IF NOT EXISTS age_attested    BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS consented_at    TIMESTAMPTZ;

COMMENT ON COLUMN user_account.terms_version   IS 'Terms of Use version string the user accepted at account creation';
COMMENT ON COLUMN user_account.privacy_version IS 'Privacy Policy version string the user accepted at account creation';
COMMENT ON COLUMN user_account.age_attested    IS 'User affirmed they meet the minimum age (16) at account creation';
COMMENT ON COLUMN user_account.consented_at    IS 'Server-side timestamp the consent was recorded';
