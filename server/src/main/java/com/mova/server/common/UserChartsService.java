package com.mova.server.common;

import lombok.RequiredArgsConstructor;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Read-only chart queries over the mirrored sync tables (spec 040).
 *
 * Extracted from the admin {@code UserDataController} so the same merge
 * rules — multi-device day merge, sleep-session dedup, all-NULL-day guards,
 * bucket downsampling — serve both callers without forking:
 *
 * <ul>
 *   <li>{@code /api/v1/admin/users/{id}/charts/*} — admin JWT + audit log
 *   <li>{@code /api/v1/me/charts/*} — the user's own JWT, self-scoped
 * </ul>
 *
 * Every method takes the target {@code userId} explicitly; the controller
 * decides whose id that is. RLS scopes these the same way either path does.
 */
@Service
@RequiredArgsConstructor
public class UserChartsService {

    private final JdbcTemplate jdbc;

    /** Daily metrics time series, day-merged across device_ids. Scores/vitals
     *  take AVG, additive metrics take MAX (same body, not additive
     *  contributions); the HAVING drops all-NULL placeholder days. */
    public List<Map<String, Object>> dailyMetrics(UUID userId, int days) {
        int safeDays = Math.min(Math.max(days, 1), 365);
        String sql = """
                SELECT day,
                       AVG(recovery) AS recovery,
                       AVG(strain) AS strain,
                       AVG(avg_hrv) AS avg_hrv,
                       AVG(resting_hr) AS resting_hr,
                       MAX(total_sleep_min) AS total_sleep_min,
                       AVG(efficiency) AS efficiency,
                       MAX(deep_min) AS deep_min,
                       MAX(rem_min) AS rem_min,
                       MAX(light_min) AS light_min,
                       MAX(disturbances) AS disturbances,
                       AVG(spo2_pct) AS spo2_pct,
                       AVG(skin_temp_dev_c) AS skin_temp_dev_c,
                       AVG(resp_rate_bpm) AS resp_rate_bpm,
                       MAX(steps) AS steps,
                       MAX(active_kcal_est) AS active_kcal_est,
                       MAX(exercise_count) AS exercise_count
                FROM daily_metric
                WHERE user_id = ? AND day >= to_char(now() - interval '%d days', 'YYYY-MM-DD')
                GROUP BY day
                HAVING COALESCE(
                    AVG(recovery), AVG(strain), AVG(avg_hrv), AVG(resting_hr), AVG(efficiency),
                    AVG(spo2_pct), AVG(skin_temp_dev_c), AVG(resp_rate_bpm),
                    MAX(total_sleep_min), MAX(deep_min), MAX(rem_min), MAX(light_min),
                    MAX(disturbances), MAX(steps), MAX(active_kcal_est), MAX(exercise_count)
                ) IS NOT NULL
                ORDER BY day ASC
                """.formatted(safeDays);
        return jdbc.queryForList(sql, userId);
    }

    /** 24-hour heart rate in 5-minute buckets. Null date → the most recent
     *  day that has HR data. */
    public List<Map<String, Object>> heartRate(UUID userId, String date) {
        long startTs, endTs;
        if (date != null && !date.isBlank()) {
            startTs = java.time.LocalDate.parse(date)
                    .atStartOfDay(java.time.ZoneOffset.UTC).toEpochSecond();
            endTs = startTs + 86400;
        } else {
            Long latest = jdbc.queryForObject(
                    "SELECT MAX(ts) FROM hr_sample WHERE user_id = ?", Long.class, userId);
            if (latest == null || latest == 0) {
                return List.of();
            }
            long dayStart = (latest / 86400) * 86400;
            startTs = dayStart;
            endTs = dayStart + 86400;
        }
        String sql = """
                SELECT (ts / 300) * 300 AS bucket_ts,
                       AVG(bpm) AS avg_bpm,
                       MIN(bpm) AS min_bpm,
                       MAX(bpm) AS max_bpm,
                       COUNT(*) AS sample_count
                FROM hr_sample
                WHERE user_id = ? AND ts >= ? AND ts < ?
                GROUP BY (ts / 300) * 300
                ORDER BY bucket_ts ASC
                """;
        return jdbc.queryForList(sql, userId, startTs, endTs);
    }

    /** Recent sleep sessions with stages, collapsed by the apps' ≥50%-overlap
     *  dedup rule (same night under two device_ids keeps one winner). */
    public List<Map<String, Object>> sleepSessions(UUID userId, int limit) {
        int safeLimit = Math.min(Math.max(limit, 1), 365);
        String sql = """
                SELECT device_id, start_ts, end_ts, efficiency, resting_hr, avg_hrv,
                       stages_json, start_ts_adjusted
                FROM sleep_session s
                WHERE s.user_id = ?
                  AND NOT EXISTS (
                      SELECT 1 FROM sleep_session o
                      WHERE o.user_id = s.user_id
                        AND o.start_ts < s.end_ts AND o.end_ts > s.start_ts
                        AND LEAST(o.end_ts, s.end_ts) - GREATEST(o.start_ts, s.start_ts)
                            >= 0.5 * LEAST(o.end_ts - o.start_ts, s.end_ts - s.start_ts)
                        AND (o.user_edited, o.end_ts - o.start_ts,
                             (o.stages_json IS NOT NULL), (o.device_id LIKE '%-mova'),
                             o.end_ts, o.device_id)
                          > (s.user_edited, s.end_ts - s.start_ts,
                             (s.stages_json IS NOT NULL), (s.device_id LIKE '%-mova'),
                             s.end_ts, s.device_id)
                  )
                ORDER BY start_ts DESC
                LIMIT ?
                """;
        return jdbc.queryForList(sql, userId, safeLimit);
    }

    /** Recent workouts with HR zones for charting. */
    public List<Map<String, Object>> workouts(UUID userId, int limit) {
        int safeLimit = Math.min(Math.max(limit, 1), 200);
        String sql = """
                SELECT device_id, start_ts, end_ts, sport, source, duration_s,
                       energy_kcal, avg_hr, max_hr, strain, distance_m, zones_json
                FROM workout
                WHERE user_id = ?
                ORDER BY start_ts DESC
                LIMIT ?
                """;
        return jdbc.queryForList(sql, userId, safeLimit);
    }

    /** Daily recovery/strain/HRV/RHR for the year heatmap — same all-NULL-day
     *  guard as {@link #dailyMetrics}. */
    public List<Map<String, Object>> recoveryHeatmap(UUID userId, int days) {
        int safeDays = Math.min(Math.max(days, 30), 730);
        String sql = """
                SELECT day,
                       AVG(recovery) AS recovery,
                       AVG(strain) AS strain,
                       AVG(avg_hrv) AS avg_hrv,
                       AVG(resting_hr) AS resting_hr
                FROM daily_metric
                WHERE user_id = ? AND day >= to_char(now() - interval '%d days', 'YYYY-MM-DD')
                GROUP BY day
                HAVING COALESCE(AVG(recovery), AVG(strain), AVG(avg_hrv), AVG(resting_hr)) IS NOT NULL
                ORDER BY day ASC
                """.formatted(safeDays);
        return jdbc.queryForList(sql, userId);
    }

    /** Per-workout HR curve in 1-minute buckets. */
    public List<Map<String, Object>> workoutHr(UUID userId, long startTs, long endTs) {
        String sql = """
                SELECT (ts / 60) * 60 AS bucket_ts,
                       AVG(bpm) AS avg_bpm,
                       MIN(bpm) AS min_bpm,
                       MAX(bpm) AS max_bpm
                FROM hr_sample
                WHERE user_id = ? AND ts >= ? AND ts < ?
                GROUP BY (ts / 60) * 60
                ORDER BY bucket_ts ASC
                """;
        return jdbc.queryForList(sql, userId, startTs, endTs);
    }

    /** Days that have HR data — newest first, for the day picker. */
    public List<String> hrDates(UUID userId) {
        String sql = """
                SELECT DISTINCT to_char(to_timestamp((ts / 86400) * 86400), 'YYYY-MM-DD') AS day
                FROM hr_sample
                WHERE user_id = ?
                ORDER BY day DESC
                LIMIT 365
                """;
        return jdbc.queryForList(sql, String.class, userId);
    }
}
