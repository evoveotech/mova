-- ============================================================================
-- V8: Anomaly detection — alert log table for persisting detected anomalies
--     and a scheduled job to periodically check for unusual patterns.
-- ============================================================================

CREATE TABLE alert_log (
    id              BIGSERIAL PRIMARY KEY,
    alert_type      VARCHAR(50) NOT NULL,   -- SYNC_FAILURE_SPIKE, UPLOAD_VOLUME_ANOMALY, QUOTA_THRESHOLD_BREACH, RAPID_SIGNUP_SPIKE
    severity        VARCHAR(20) NOT NULL,   -- INFO, WARNING, CRITICAL
    user_id         UUID REFERENCES user_account(id) ON DELETE SET NULL,  -- nullable for system-wide alerts
    message         TEXT NOT NULL,
    metadata        JSONB,
    acknowledged    BOOLEAN NOT NULL DEFAULT false,
    acknowledged_by UUID REFERENCES admin_account(id) ON DELETE SET NULL,
    acknowledged_at TIMESTAMPTZ,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_alert_log_created ON alert_log(created_at DESC);
CREATE INDEX idx_alert_log_severity ON alert_log(severity, created_at DESC) WHERE acknowledged = false;
CREATE INDEX idx_alert_log_user ON alert_log(user_id, created_at DESC) WHERE user_id IS NOT NULL;
CREATE INDEX idx_alert_log_type ON alert_log(alert_type, created_at DESC);
