-- ============================================================================
-- V6: Operational KPIs — daily user activity tracking for DAU/MAU, signups,
--     sync success/failure counts, and storage growth measurement.
-- ============================================================================

-- Daily user activity: one row per user per day they performed a sync operation.
-- Populated by KpiService on each upload/pull. Used for DAU/MAU charts.
CREATE TABLE daily_user_activity (
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    day         DATE NOT NULL,
    uploads     INTEGER NOT NULL DEFAULT 0,
    pulls       INTEGER NOT NULL DEFAULT 0,
    rows_synced BIGINT NOT NULL DEFAULT 0,
    first_seen  TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_seen   TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, day)
);

CREATE INDEX idx_daily_user_activity_day ON daily_user_activity(day DESC);

-- Sync operation log: lightweight audit of sync operations for success rate tracking.
-- Not as detailed as audit_log — just enough for KPI dashboards.
CREATE TABLE sync_operation_log (
    id          BIGSERIAL PRIMARY KEY,
    user_id     UUID NOT NULL REFERENCES user_account(id) ON DELETE CASCADE,
    operation   VARCHAR(10) NOT NULL,  -- 'UPLOAD' or 'PULL'
    table_name  VARCHAR(100) NOT NULL,
    row_count   INTEGER NOT NULL DEFAULT 0,
    success     BOOLEAN NOT NULL DEFAULT true,
    error_msg   TEXT,
    duration_ms BIGINT,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_sync_op_log_created ON sync_operation_log(created_at DESC);
CREATE INDEX idx_sync_op_log_user ON sync_operation_log(user_id, created_at DESC);

-- Materialized view: daily KPI summary (DAU, uploads, pulls, rows synced)
-- Refreshed on dashboard load or via scheduled job.
CREATE MATERIALIZED VIEW daily_kpi_summary AS
SELECT day,
       COUNT(DISTINCT user_id) AS dau,
       SUM(uploads) AS total_uploads,
       SUM(pulls) AS total_pulls,
       SUM(rows_synced) AS total_rows_synced
FROM daily_user_activity
GROUP BY day
ORDER BY day DESC;

CREATE UNIQUE INDEX idx_daily_kpi_summary_day ON daily_kpi_summary(day);

-- Materialized view: storage growth per user (top consumers)
CREATE MATERIALIZED VIEW storage_growth AS
SELECT user_id,
       total_rows,
       tables_used,
       (total_rows * 0.5) AS estimated_kb  -- rough estimate: ~0.5KB per row avg
FROM user_data_stats
ORDER BY total_rows DESC;

CREATE UNIQUE INDEX idx_storage_growth_user ON storage_growth(user_id);
