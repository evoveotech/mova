-- V23: Coach / partner read-sharing (spec 039)
--
--   • One row per share link. The token itself is NEVER stored — only its
--     sha256 — so a database leak does not leak live links. The plaintext
--     token is returned to the owner exactly once, at creation.
--   • Revocation is soft (`revoked_at`): a dead link keeps its audit row and
--     serves 410 Gone rather than vanishing without a trace.
--   • NO row-level security here: `share_link` is bookkeeping, not per-user
--     biometric data — the public `/api/v1/shared/{token}` lookup must find
--     a link by hash without a tenant context (same rationale that excludes
--     user_account / refresh_token in V13). The biometric reads it unlocks
--     DO run under the owner's tenant scope (TenantContext →
--     app.current_user_id → RLS on the data tables).
--   • Granted to mova_app for the authenticated owner CRUD path.

CREATE TABLE IF NOT EXISTS share_link (
    id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id          UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    token_hash       BYTEA NOT NULL UNIQUE,          -- sha256 of the opaque token
    label            TEXT,                           -- owner-chosen, e.g. "Coach Sam"
    created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at       TIMESTAMPTZ,                    -- NULL = no expiry
    revoked_at       TIMESTAMPTZ,                    -- NULL = live
    last_accessed_at TIMESTAMPTZ                     -- last successful read
);

CREATE INDEX IF NOT EXISTS share_link_user_idx ON share_link (user_id);
-- The hot lookup is live-link-by-hash; the partial index keeps revoked links
-- from bloating it.
CREATE INDEX IF NOT EXISTS share_link_token_live_idx
    ON share_link (token_hash) WHERE revoked_at IS NULL;

GRANT SELECT, INSERT, UPDATE, DELETE ON share_link TO mova_app;
