package com.mova.server.admin.controller;

import com.mova.server.admin.service.AuditLogService;
import com.mova.server.common.AdminSecurityUtils;
import jakarta.servlet.http.HttpServletRequest;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.web.bind.annotation.*;

import java.util.*;

/**
 * Read-only chart data endpoints for the admin dashboard's user data explorer.
 * Returns time-series and aggregate data mirroring the mobile app's visualizations
 * (recovery/strain/HRV/RHR trends, 24h HR, sleep sessions, workouts, recovery heatmap).
 */
@RestController
@RequestMapping("/api/v1/admin/users/{userId}/charts")
@RequiredArgsConstructor
@Slf4j
@PreAuthorize("hasAnyRole('SUPER_ADMIN','COMPLIANCE_OFFICER','SUPPORT_AGENT','READ_ONLY_AUDITOR')")
public class UserDataController {

    private final JdbcTemplate jdbc;
    private final AuditLogService auditLogService;

    // == Daily metrics time series (recovery, strain, HRV, RHR, sleep, steps, etc.) ==

    @GetMapping("/daily-metrics")
    public ResponseEntity<List<Map<String, Object>>> dailyMetrics(
            @PathVariable UUID userId,
            @RequestParam(defaultValue = "30") int days,
            HttpServletRequest request) {
        auditLogService.logAdminAction(
                AdminSecurityUtils.currentAdminId(), null,
                "user.charts.daily", "USER", userId.toString(),
                Map.of("days", days), request.getRemoteAddr(), request.getHeader("User-Agent"));

        int safeDays = Math.min(Math.max(days, 1), 365);
        // Aggregate across multiple devices per day: AVG for scores/vitals, SUM for additive metrics
        String sql = """
                SELECT day,
                       AVG(recovery) AS recovery,
                       AVG(strain) AS strain,
                       AVG(avg_hrv) AS avg_hrv,
                       AVG(resting_hr) AS resting_hr,
                       SUM(total_sleep_min) AS total_sleep_min,
                       AVG(efficiency) AS efficiency,
                       SUM(deep_min) AS deep_min,
                       SUM(rem_min) AS rem_min,
                       SUM(light_min) AS light_min,
                       SUM(disturbances) AS disturbances,
                       AVG(spo2_pct) AS spo2_pct,
                       AVG(skin_temp_dev_c) AS skin_temp_dev_c,
                       AVG(resp_rate_bpm) AS resp_rate_bpm,
                       SUM(steps) AS steps,
                       SUM(active_kcal_est) AS active_kcal_est,
                       SUM(exercise_count) AS exercise_count
                FROM daily_metric
                WHERE user_id = ? AND day >= to_char(now() - interval '%d days', 'YYYY-MM-DD')
                GROUP BY day
                ORDER BY day ASC
                """.formatted(safeDays);

        List<Map<String, Object>> rows = jdbc.queryForList(sql, userId);
        return ResponseEntity.ok(rows);
    }

    // == 24-hour heart rate samples for a specific day ==

    @GetMapping("/hr")
    public ResponseEntity<List<Map<String, Object>>> heartRate(
            @PathVariable UUID userId,
            @RequestParam(required = false) String date,
            HttpServletRequest request) {
        auditLogService.logAdminAction(
                AdminSecurityUtils.currentAdminId(), null,
                "user.charts.hr", "USER", userId.toString(),
                date != null ? Map.of("date", date) : Map.of(),
                request.getRemoteAddr(), request.getHeader("User-Agent"));

        // If no date specified, use the most recent day that has HR data
        long startTs, endTs;
        if (date != null && !date.isBlank()) {
            // Parse YYYY-MM-DD to epoch seconds (UTC)
            startTs = java.time.LocalDate.parse(date)
                    .atStartOfDay(java.time.ZoneOffset.UTC).toEpochSecond();
            endTs = startTs + 86400;
        } else {
            // Find the latest HR sample timestamp and use that day
            Long latest = jdbc.queryForObject(
                    "SELECT MAX(ts) FROM hr_sample WHERE user_id = ?", Long.class, userId);
            if (latest == null || latest == 0) {
                return ResponseEntity.ok(List.of());
            }
            long dayStart = (latest / 86400) * 86400;
            startTs = dayStart;
            endTs = dayStart + 86400;
        }

        // Downsample: average into 5-minute buckets to keep payload small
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
        List<Map<String, Object>> rows = jdbc.queryForList(sql, userId, startTs, endTs);
        return ResponseEntity.ok(rows);
    }

    // == Sleep sessions (recent) with stages for hypnogram ==

    @GetMapping("/sleep-sessions")
    public ResponseEntity<List<Map<String, Object>>> sleepSessions(
            @PathVariable UUID userId,
            @RequestParam(defaultValue = "30") int limit,
            HttpServletRequest request) {
        auditLogService.logAdminAction(
                AdminSecurityUtils.currentAdminId(), null,
                "user.charts.sleep", "USER", userId.toString(),
                Map.of("limit", limit), request.getRemoteAddr(), request.getHeader("User-Agent"));

        int safeLimit = Math.min(Math.max(limit, 1), 365);
        String sql = """
                SELECT device_id, start_ts, end_ts, efficiency, resting_hr, avg_hrv,
                       stages_json, start_ts_adjusted
                FROM sleep_session
                WHERE user_id = ?
                ORDER BY start_ts DESC
                LIMIT ?
                """;
        List<Map<String, Object>> rows = jdbc.queryForList(sql, userId, safeLimit);
        return ResponseEntity.ok(rows);
    }

    // == Workouts (recent) with HR zones for charting ==

    @GetMapping("/workouts")
    public ResponseEntity<List<Map<String, Object>>> workouts(
            @PathVariable UUID userId,
            @RequestParam(defaultValue = "20") int limit,
            HttpServletRequest request) {
        auditLogService.logAdminAction(
                AdminSecurityUtils.currentAdminId(), null,
                "user.charts.workouts", "USER", userId.toString(),
                Map.of("limit", limit), request.getRemoteAddr(), request.getHeader("User-Agent"));

        int safeLimit = Math.min(Math.max(limit, 1), 200);
        String sql = """
                SELECT device_id, start_ts, end_ts, sport, source, duration_s,
                       energy_kcal, avg_hr, max_hr, strain, distance_m, zones_json
                FROM workout
                WHERE user_id = ?
                ORDER BY start_ts DESC
                LIMIT ?
                """;
        List<Map<String, Object>> rows = jdbc.queryForList(sql, userId, safeLimit);
        return ResponseEntity.ok(rows);
    }

    // == Recovery heatmap (year of daily recovery scores) ==

    @GetMapping("/recovery-heatmap")
    public ResponseEntity<List<Map<String, Object>>> recoveryHeatmap(
            @PathVariable UUID userId,
            @RequestParam(defaultValue = "365") int days,
            HttpServletRequest request) {
        auditLogService.logAdminAction(
                AdminSecurityUtils.currentAdminId(), null,
                "user.charts.heatmap", "USER", userId.toString(),
                Map.of("days", days), request.getRemoteAddr(), request.getHeader("User-Agent"));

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
                ORDER BY day ASC
                """.formatted(safeDays);
        List<Map<String, Object>> rows = jdbc.queryForList(sql, userId);
        return ResponseEntity.ok(rows);
    }

    // == Workout HR curve (heart rate samples during a specific workout) ==

    @GetMapping("/workouts/{startTs}/hr")
    public ResponseEntity<List<Map<String, Object>>> workoutHr(
            @PathVariable UUID userId,
            @PathVariable long startTs,
            @RequestParam long endTs,
            HttpServletRequest request) {
        auditLogService.logAdminAction(
                AdminSecurityUtils.currentAdminId(), null,
                "user.charts.workout_hr", "USER", userId.toString(),
                Map.of("startTs", startTs, "endTs", endTs),
                request.getRemoteAddr(), request.getHeader("User-Agent"));

        // 1-minute buckets for workout HR curve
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
        List<Map<String, Object>> rows = jdbc.queryForList(sql, userId, startTs, endTs);
        return ResponseEntity.ok(rows);
    }

    // == Available HR dates (which days have HR data for this user) ==

    @GetMapping("/hr-dates")
    public ResponseEntity<List<String>> hrDates(
            @PathVariable UUID userId,
            HttpServletRequest request) {
        auditLogService.logAdminAction(
                AdminSecurityUtils.currentAdminId(), null,
                "user.charts.hr_dates", "USER", userId.toString(), Map.of(),
                request.getRemoteAddr(), request.getHeader("User-Agent"));

        String sql = """
                SELECT DISTINCT to_char(to_timestamp((ts / 86400) * 86400), 'YYYY-MM-DD') AS day
                FROM hr_sample
                WHERE user_id = ?
                ORDER BY day DESC
                LIMIT 365
                """;
        List<String> dates = jdbc.queryForList(sql, String.class, userId);
        return ResponseEntity.ok(dates);
    }
}
