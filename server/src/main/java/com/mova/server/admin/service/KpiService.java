package com.noop.server.admin.service;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.scheduling.annotation.Async;
import org.springframework.stereotype.Service;

import java.time.LocalDate;
import java.util.UUID;

/**
 * Records operational KPIs (daily user activity + sync operation log) for the
 * admin dashboard. Sync activity is recorded asynchronously so it never delays
 * the strap-sync path on the client (the #1314 precedent: receiver bookkeeping
 * must not block the upload response).
 */
@Service
@RequiredArgsConstructor
@Slf4j
public class KpiService {

    private final JdbcTemplate jdbc;

    @Async
    public void recordSyncActivity(UUID userId, String operation, String tableName,
                                   int rowCount, boolean success, String errorMsg, long durationMs) {
        try {
            // Upsert daily_user_activity
            jdbc.update("""
                    INSERT INTO daily_user_activity (user_id, day, uploads, pulls, rows_synced, first_seen, last_seen)
                    VALUES (?, ?, ?, ?, ?, now(), now())
                    ON CONFLICT (user_id, day) DO UPDATE SET
                        uploads = daily_user_activity.uploads + CASE WHEN ? = 'UPLOAD' THEN 1 ELSE 0 END,
                        pulls   = daily_user_activity.pulls   + CASE WHEN ? = 'PULL'   THEN 1 ELSE 0 END,
                        rows_synced = daily_user_activity.rows_synced + ?,
                        last_seen = now()
                    """,
                    userId, LocalDate.now(),
                    operation.equals("UPLOAD") ? 1 : 0,
                    operation.equals("PULL") ? 1 : 0,
                    rowCount,
                    operation, operation, rowCount);

            // Append sync_operation_log
            jdbc.update("""
                    INSERT INTO sync_operation_log (user_id, operation, table_name, row_count, success, error_msg, duration_ms)
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    """,
                    userId, operation, tableName, rowCount, success, errorMsg, durationMs);
        } catch (Exception e) {
            // KPI recording must never fail a sync; log and continue.
            log.warn("Failed to record KPI for user={} op={} table={}: {}", userId, operation, tableName, e.getMessage());
        }
    }
}
