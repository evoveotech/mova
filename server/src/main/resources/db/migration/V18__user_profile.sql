-- ============================================================================
-- V18: user_profile — the unified body profile, one row per account.
--     docs/proposals/unified-profile-sync.md splits the profile into identity
--     (user_account + oauth_connection, unchanged) and a body profile that
--     follows the account across devices: date of birth, sex, weight, height,
--     waist, HRmax override, HR-zone thresholds, manual steps coefficient —
--     plus per-field edit timestamps that drive the last-write-wins merge
--     (spec §3.3).
--
--     The whole JSON document is stored envelope-encrypted — AES-256-GCM under
--     the user's DEK (the V12 path, same treatment as the biometric BYTEA
--     columns): DOB/sex/weight are GDPR Art-9-adjacent, so the column never
--     holds plaintext. ON DELETE CASCADE covers GDPR erasure; the admin
--     export path decrypts the document into the Art-20 export.
--
--     RLS per ADR-016: user_profile_tenant_isolation, same template as
--     V13/V14. The grant targets `mova_app` — the app role V13 created as
--     `noop_app` was renamed to `mova_app` by V14 §0 (rename preserves the
--     OID, and V14 guarantees mova_app exists on every DB that reaches V18).
--
--     The table is NOT in the sync TableRegistry — it is served through
--     GET/PUT /api/v1/profile only (a single merged document per user, not a
--     row stream). It is also excluded from the user_data_stats /
--     global_table_stats materialized views (single row, not sync traffic).
-- ============================================================================

CREATE TABLE IF NOT EXISTS user_profile (
    user_id           UUID PRIMARY KEY REFERENCES user_account(id) ON DELETE CASCADE,
    payload_encrypted BYTEA NOT NULL,            -- whole profile document, IV||ciphertext under the user's DEK
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMENT ON TABLE user_profile IS 'Unified body profile per account — JSON document envelope-encrypted (V12 DEK path). Served via GET/PUT /api/v1/profile, not the table-sync path';
COMMENT ON COLUMN user_profile.payload_encrypted IS 'AES-256-GCM ciphertext: IV||ct of the profile document {fields, fieldTimestamps, updatedAt} under the user DEK';

ALTER TABLE user_profile ENABLE ROW LEVEL SECURITY;
ALTER TABLE user_profile FORCE ROW LEVEL SECURITY;
CREATE POLICY user_profile_tenant_isolation ON user_profile
    FOR ALL
    USING (user_id = app_current_user_id())
    WITH CHECK (user_id = app_current_user_id());
GRANT SELECT, INSERT, UPDATE, DELETE ON user_profile TO mova_app;
