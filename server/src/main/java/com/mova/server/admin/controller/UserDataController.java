package com.mova.server.admin.controller;

import com.mova.server.admin.service.AuditLogService;
import com.mova.server.common.AdminSecurityUtils;
import com.mova.server.common.UserChartsService;
import jakarta.servlet.http.HttpServletRequest;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.web.bind.annotation.*;

import java.util.*;

/**
 * Read-only chart data endpoints for the admin dashboard's user data explorer.
 * Returns time-series and aggregate data mirroring the mobile app's visualizations
 * (recovery/strain/HRV/RHR trends, 24h HR, sleep sessions, workouts, recovery heatmap).
 *
 * The SQL itself lives in {@link UserChartsService} (spec 040) so the
 * user-facing `/api/v1/me/charts/*` surface runs the identical merge rules;
 * this controller adds admin auth + the audit trail.
 */
@RestController
@RequestMapping("/api/v1/admin/users/{userId}/charts")
@RequiredArgsConstructor
@Slf4j
@PreAuthorize("hasAnyRole('SUPER_ADMIN','COMPLIANCE_OFFICER','SUPPORT_AGENT','READ_ONLY_AUDITOR')")
public class UserDataController {

    private final UserChartsService charts;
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
        return ResponseEntity.ok(charts.dailyMetrics(userId, days));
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
        return ResponseEntity.ok(charts.heartRate(userId, date));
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
        return ResponseEntity.ok(charts.sleepSessions(userId, limit));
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
        return ResponseEntity.ok(charts.workouts(userId, limit));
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
        return ResponseEntity.ok(charts.recoveryHeatmap(userId, days));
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
        return ResponseEntity.ok(charts.workoutHr(userId, startTs, endTs));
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
        return ResponseEntity.ok(charts.hrDates(userId));
    }
}
