-- ============================================================================
-- V3: Enterprise admin system — admin accounts, RBAC, audit log, user status,
--     and materialized views to fix the N+1 query problem in AdminService.
-- ============================================================================

-- == Admin accounts (replaces the single shared X-Admin-Token) ==
CREATE TABLE admin_account (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email           VARCHAR(255) NOT NULL UNIQUE,
    password_hash   VARCHAR(255) NOT NULL,
    display_name    VARCHAR(255),
    status          VARCHAR(20)  NOT NULL DEFAULT 'ACTIVE',  -- ACTIVE, SUSPENDED, DISABLED
    last_login_at   TIMESTAMPTZ,
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ  NOT NULL DEFAULT now()
);

-- == Admin roles (RBAC) ==
CREATE TABLE admin_role (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name        VARCHAR(50)  NOT NULL UNIQUE,
    description TEXT
);

-- Seed the five enterprise roles
INSERT INTO admin_role (name, description) VALUES
    ('SUPER_ADMIN',       'Full system access, can manage other admins and configuration'),
    ('COMPLIANCE_OFFICER','Read-only access to all data for audits, cannot modify users'),
    ('SUPPORT_AGENT',     'View user data, reset sessions, impersonate with justification'),
    ('DATA_ANALYST',      'Read-only access to aggregated/anonymized data, no PII access'),
    ('READ_ONLY_AUDITOR', 'View audit logs and compliance reports only');

-- == Admin role assignments (denormalized — role_name stored directly) ==
CREATE TABLE admin_role_assignment (
    id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    admin_id   UUID NOT NULL REFERENCES admin_account(id) ON DELETE CASCADE,
    role_name  VARCHAR(50) NOT NULL,
    granted_by UUID REFERENCES admin_account(id),
    granted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (admin_id, role_name)
);

CREATE INDEX idx_admin_role_assignment_admin ON admin_role_assignment(admin_id);

-- == Audit log (append-only, tamper-evident) ==
-- Every admin action, auth event, and data access is logged here.
-- Retention: 7 years (SOC 2 / HIPAA requirement). Implement purge via separate job.
CREATE TABLE audit_log (
    id           BIGSERIAL PRIMARY KEY,
    actor_type   VARCHAR(20)  NOT NULL,             -- ADMIN, USER, SYSTEM
    actor_id     UUID,                               -- admin_account.id or user_account.id
    actor_email  VARCHAR(255),                       -- denormalized for query convenience
    action       VARCHAR(100) NOT NULL,              -- e.g. user.suspend, user.delete, data.export
    target_type  VARCHAR(50),                        -- USER, ADMIN, TABLE, SYSTEM
    target_id    VARCHAR(255),                       -- UUID or table name
    metadata     JSONB        NOT NULL DEFAULT '{}',-- additional context (reason, filters, etc.)
    ip_address   VARCHAR(45),                        -- IPv4 or IPv6 address (max 45 chars)
    user_agent   TEXT,
    created_at   TIMESTAMPTZ  NOT NULL DEFAULT now()
);

-- Prevent DELETE on audit_log (tamper-evidence — entries cannot be removed).
-- UPDATE is allowed because Hibernate's IDENTITY/flush lifecycle may issue
-- UPDATEs after INSERT. The created_at column is marked updatable=false in
-- the entity to prevent timestamp tampering. For full WORM guarantees, use
-- a separate append-only store or pg_audit extension in production.
CREATE OR REPLACE FUNCTION prevent_audit_log_delete()
RETURNS TRIGGER AS $$
BEGIN
    RAISE EXCEPTION 'audit_log is append-only — DELETE is not allowed';
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER no_delete_audit_log
    BEFORE DELETE ON audit_log
    FOR EACH ROW EXECUTE FUNCTION prevent_audit_log_delete();

-- Indexes for common audit queries
CREATE INDEX idx_audit_log_actor      ON audit_log(actor_id, created_at DESC);
CREATE INDEX idx_audit_log_action     ON audit_log(action, created_at DESC);
CREATE INDEX idx_audit_log_target     ON audit_log(target_type, target_id, created_at DESC);
CREATE INDEX idx_audit_log_created    ON audit_log(created_at DESC);

-- == User account status (for suspend/ban/soft-delete lifecycle) ==
ALTER TABLE user_account ADD COLUMN status      VARCHAR(20) NOT NULL DEFAULT 'ACTIVE'; -- ACTIVE, SUSPENDED, BANNED, DELETED
ALTER TABLE user_account ADD COLUMN deleted_at  TIMESTAMPTZ;
ALTER TABLE user_account ADD COLUMN suspended_at TIMESTAMPTZ;
ALTER TABLE user_account ADD COLUMN suspended_reason TEXT;

CREATE INDEX idx_user_account_status ON user_account(status);
CREATE INDEX idx_user_account_deleted ON user_account(deleted_at) WHERE deleted_at IS NOT NULL;

-- == Materialized view: per-user data summary (fixes N+1 in AdminService) ==
-- Replaces the per-user-per-table COUNT(*) loop with a single MV scan.
-- Refreshed concurrently (non-blocking) on dashboard load or via scheduled job.
CREATE MATERIALIZED VIEW user_data_stats AS
SELECT user_id,
       SUM(row_count)    AS total_rows,
       COUNT(*) FILTER (WHERE row_count > 0) AS tables_used
FROM (
    SELECT user_id, COUNT(*) AS row_count FROM device              GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM paired_device        GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM day_ownership        GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM hr_sample            GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM rr_interval          GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM event                GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM battery              GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM spo2_sample          GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM skin_temp_sample     GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM resp_sample          GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM gravity_sample       GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM step_sample          GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM ppg_hr_sample        GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM sleep_state_sample   GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM raw_batch            GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM cursors              GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM sleep_session        GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM daily_metric         GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM journal              GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM workout              GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM apple_daily          GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM metric_series        GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM lab_marker           GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM live_session         GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM dismissed_workout    GROUP BY user_id
    UNION ALL
    SELECT user_id, COUNT(*) AS row_count FROM dismissed_sleep      GROUP BY user_id
) t
GROUP BY user_id;

CREATE UNIQUE INDEX idx_user_data_stats_user ON user_data_stats(user_id);

-- == Materialized view: global per-table stats (fixes N+1 in dashboard) ==
-- Replaces the per-table COUNT(*) loop with a single MV scan.
CREATE MATERIALIZED VIEW global_table_stats AS
SELECT * FROM (
    SELECT 'device'            AS table_name, COUNT(*) AS row_count, COALESCE(MAX(server_updated_at), 0) AS last_updated FROM device
    UNION ALL
    SELECT 'paired_device',     COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM paired_device
    UNION ALL
    SELECT 'day_ownership',     COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM day_ownership
    UNION ALL
    SELECT 'hr_sample',         COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM hr_sample
    UNION ALL
    SELECT 'rr_interval',       COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM rr_interval
    UNION ALL
    SELECT 'event',             COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM event
    UNION ALL
    SELECT 'battery',           COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM battery
    UNION ALL
    SELECT 'spo2_sample',       COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM spo2_sample
    UNION ALL
    SELECT 'skin_temp_sample',  COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM skin_temp_sample
    UNION ALL
    SELECT 'resp_sample',       COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM resp_sample
    UNION ALL
    SELECT 'gravity_sample',    COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM gravity_sample
    UNION ALL
    SELECT 'step_sample',       COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM step_sample
    UNION ALL
    SELECT 'ppg_hr_sample',     COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM ppg_hr_sample
    UNION ALL
    SELECT 'sleep_state_sample',COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM sleep_state_sample
    UNION ALL
    SELECT 'raw_batch',         COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM raw_batch
    UNION ALL
    SELECT 'cursors',           COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM cursors
    UNION ALL
    SELECT 'sleep_session',     COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM sleep_session
    UNION ALL
    SELECT 'daily_metric',      COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM daily_metric
    UNION ALL
    SELECT 'journal',           COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM journal
    UNION ALL
    SELECT 'workout',           COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM workout
    UNION ALL
    SELECT 'apple_daily',       COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM apple_daily
    UNION ALL
    SELECT 'metric_series',     COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM metric_series
    UNION ALL
    SELECT 'lab_marker',        COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM lab_marker
    UNION ALL
    SELECT 'live_session',      COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM live_session
    UNION ALL
    SELECT 'dismissed_workout', COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM dismissed_workout
    UNION ALL
    SELECT 'dismissed_sleep',   COUNT(*), COALESCE(MAX(server_updated_at), 0) FROM dismissed_sleep
) s;

CREATE UNIQUE INDEX idx_global_table_stats_name ON global_table_stats(table_name);
