-- V24: End-to-end encryption tier (spec 010)
--
--   • e2e_bundle holds the account's key bundle: KDF salt + the data key
--     wrapped by a KEK derived from the user's recovery phrase. The server
--     never sees the DEK or the phrase — bundle presence is also the "E2E
--     enabled" flag (no separate mode column to drift).
--   • e2e_row is the ciphertext mirror for opted-in accounts: one row per
--     synced row, keyed by a client-computed blind index (HMAC of the
--     natural key under the DEK) so upsert dedup works exactly like the
--     plaintext mirrors while staying opaque to the server.
--   • server_updated_at mirrors the plaintext mirrors' epoch-second stamp so
--     pull cursors behave identically (asc `since` / desc `before` paging).
--   • Both tables get the V13 RLS template (app.current_user_id GUC) — the
--     owner can read/write only their own bundle and rows.

CREATE TABLE IF NOT EXISTS e2e_bundle (
    user_id         UUID PRIMARY KEY REFERENCES user_account(id) ON DELETE CASCADE,
    kdf_salt        BYTEA NOT NULL,                -- 16 bytes, PBKDF2 salt
    wrapped_dek     BYTEA NOT NULL,                -- nonce || AES-256-GCM(KEK, DEK) || tag
    kdf_iterations  INT  NOT NULL,
    key_version     INT  NOT NULL DEFAULT 1,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS e2e_row (
    user_id           UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    table_name        TEXT NOT NULL,               -- a TableRegistry name
    blind_key         BYTEA NOT NULL,              -- 16-byte HMAC-derived dedup key
    ciphertext        BYTEA NOT NULL,              -- nonce || AES-256-GCM(row) || tag
    server_updated_at BIGINT NOT NULL DEFAULT (extract(epoch from now()))::bigint,
    PRIMARY KEY (user_id, table_name, blind_key)
);

CREATE INDEX IF NOT EXISTS e2e_row_pull_idx
    ON e2e_row (user_id, table_name, server_updated_at);

ALTER TABLE e2e_row ENABLE ROW LEVEL SECURITY;
ALTER TABLE e2e_row FORCE ROW LEVEL SECURITY;
CREATE POLICY e2e_row_tenant_isolation ON e2e_row
    FOR ALL
    USING (user_id = app_current_user_id())
    WITH CHECK (user_id = app_current_user_id());

ALTER TABLE e2e_bundle ENABLE ROW LEVEL SECURITY;
ALTER TABLE e2e_bundle FORCE ROW LEVEL SECURITY;
CREATE POLICY e2e_bundle_tenant_isolation ON e2e_bundle
    FOR ALL
    USING (user_id = app_current_user_id())
    WITH CHECK (user_id = app_current_user_id());

GRANT SELECT, INSERT, UPDATE, DELETE ON e2e_row TO mova_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON e2e_bundle TO mova_app;
