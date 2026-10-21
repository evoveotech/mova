package com.noop.server.sync.service;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

import java.util.UUID;

/**
 * Enforces per-user storage quotas before uploads land. A user without an
 * explicit {@code user_quota} row gets the default row limit. Quota checks
 * run synchronously before the batch upsert so an over-quota upload is rejected
 * with 413 before any row is written.
 */
@Service
@RequiredArgsConstructor
@Slf4j
public class QuotaService {

    private final JdbcTemplate jdbc;

    @Value("${noop.sync.quota-enabled:true}")
    private boolean quotaEnabled;

    @Value("${noop.sync.default-quota-rows:100000}")
    private long defaultMaxRows;

    /**
     * Throws {@link QuotaExceededException} if adding {@code incomingRows} would
     * push the user past their configured row limit. A no-op when quota
     * enforcement is disabled via {@code noop.sync.quota-enabled}.
     */
    public void checkQuota(UUID userId, int incomingRows) {
        if (!quotaEnabled) {
            return;
        }
        Long maxRows = jdbc.query(
                "SELECT max_rows, enforced FROM user_quota WHERE user_id = ?",
                rs -> {
                    if (!rs.next()) return null;
                    if (!rs.getBoolean("enforced")) return Long.MAX_VALUE;
                    return rs.getLong("max_rows");
                },
                userId);
        long limit = maxRows != null ? maxRows : defaultMaxRows;
        Long current = jdbc.queryForObject(
                "SELECT COALESCE(SUM(cnt), 0) FROM ("
                        + "SELECT COUNT(*) AS cnt FROM hr_sample WHERE user_id = ? UNION ALL "
                        + "SELECT COUNT(*) FROM rr_interval WHERE user_id = ? UNION ALL "
                        + "SELECT COUNT(*) FROM daily_metric WHERE user_id = ? UNION ALL "
                        + "SELECT COUNT(*) FROM sleep_session WHERE user_id = ?"
                        + ") t",
                Long.class, userId, userId, userId, userId);
        long total = current != null ? current : 0;
        if (total + incomingRows > limit) {
            throw new QuotaExceededException(
                    "Quota exceeded: " + (total + incomingRows) + " > " + limit + " rows for user " + userId);
        }
    }

    /** Thrown when an upload would exceed the user's row quota. */
    public static class QuotaExceededException extends RuntimeException {
        public QuotaExceededException(String message) {
            super(message);
        }
    }
}
