-- V22: Server-side .movabak backup slot (spec 038)
--
--   • One opaque backup blob per account in `user_backup`. The payload is the
--     client's whole-database .movabak ZIP, envelope-encrypted at rest under
--     the caller's per-user DEK (EnvelopeEncryptionService / ADR-015) — the
--     stored BYTEA is IV||ciphertext, never a readable ZIP.
--   • Single row per user (PK user_id): PUT upserts the slot.
--   • RLS tenant policy + mova_app DML grant per the V13/V15 pattern.
--   • The blob is NOT a syncable table — it does not join TableRegistry or the
--     materialized stats views.

CREATE TABLE IF NOT EXISTS user_backup (
    user_id         UUID PRIMARY KEY REFERENCES user_account(id) ON DELETE CASCADE,
    payload         BYTEA NOT NULL,             -- envelope-encrypted (IV||ct)
    payload_sha256  CHAR(64) NOT NULL,          -- sha256 of the PLAINTEXT bytes the client sent
    payload_bytes   BIGINT NOT NULL,
    device_label    TEXT,
    app_version     TEXT,
    uploaded_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);

DO $$
BEGIN
    EXECUTE 'ALTER TABLE user_backup ENABLE ROW LEVEL SECURITY';
    EXECUTE 'ALTER TABLE user_backup FORCE ROW LEVEL SECURITY';
    EXECUTE $f$
        CREATE POLICY user_backup_tenant_isolation ON user_backup
        FOR ALL
        USING (user_id = app_current_user_id())
        WITH CHECK (user_id = app_current_user_id())
    $f$;
    EXECUTE 'GRANT SELECT, INSERT, UPDATE, DELETE ON user_backup TO mova_app';
END;
$$;
