package com.mova.server.me.controller;

import com.mova.server.auth.dto.AccountInfoResponse;
import com.mova.server.auth.service.AccountService;
import com.mova.server.common.SecurityUtils;
import com.mova.server.common.UserChartsService;
import com.mova.server.sync.dto.SyncStatusResponse;
import com.mova.server.sync.service.SyncService;
import lombok.RequiredArgsConstructor;
import org.springframework.http.ResponseEntity;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.*;

import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * User-facing read-only dashboard API (spec 040). Every endpoint is scoped
 * to the caller's own {@link SecurityUtils#currentUserId()} — the path
 * carries no user id at all, so cross-user reads are impossible by
 * construction. The chart queries are shared with the admin surface via
 * {@link UserChartsService}; this controller adds no audit rows (audit is
 * for admin actions on other users' data — self-reads are ordinary traffic,
 * NFR-02).
 */
@RestController
@RequestMapping("/api/v1/me")
@RequiredArgsConstructor
public class MeDataController {

    private final UserChartsService charts;
    private final SyncService syncService;
    private final AccountService accountService;
    private final JdbcTemplate jdbc;

    /** Header strip for me.html: account identity + per-table mirror counts +
     *  the E2E flag so the page can label the truncation honestly. */
    @GetMapping("/summary")
    public ResponseEntity<Map<String, Object>> summary() {
        UUID userId = SecurityUtils.currentUserId();
        AccountInfoResponse info = accountService.getAccountInfo(userId);
        SyncStatusResponse status = syncService.status();
        Integer e2eRows = jdbc.queryForObject(
                "SELECT count(*) FROM e2e_bundle WHERE user_id = ?",
                Integer.class, userId);
        return ResponseEntity.ok(Map.of(
                "email", info.email() != null ? info.email() : "",
                "displayName", info.displayName() != null ? info.displayName() : "",
                "emailVerified", info.emailVerified(),
                "e2e", e2eRows != null && e2eRows > 0,
                "tables", status.tables()));
    }

    @GetMapping("/charts/daily-metrics")
    public ResponseEntity<List<Map<String, Object>>> dailyMetrics(
            @RequestParam(defaultValue = "30") int days) {
        return ResponseEntity.ok(charts.dailyMetrics(SecurityUtils.currentUserId(), days));
    }

    @GetMapping("/charts/recovery-heatmap")
    public ResponseEntity<List<Map<String, Object>>> recoveryHeatmap(
            @RequestParam(defaultValue = "365") int days) {
        return ResponseEntity.ok(charts.recoveryHeatmap(SecurityUtils.currentUserId(), days));
    }

    @GetMapping("/charts/sleep-sessions")
    public ResponseEntity<List<Map<String, Object>>> sleepSessions(
            @RequestParam(defaultValue = "30") int limit) {
        return ResponseEntity.ok(charts.sleepSessions(SecurityUtils.currentUserId(), limit));
    }

    @GetMapping("/charts/workouts")
    public ResponseEntity<List<Map<String, Object>>> workouts(
            @RequestParam(defaultValue = "20") int limit) {
        return ResponseEntity.ok(charts.workouts(SecurityUtils.currentUserId(), limit));
    }

    @GetMapping("/charts/hr")
    public ResponseEntity<List<Map<String, Object>>> heartRate(
            @RequestParam(required = false) String date) {
        return ResponseEntity.ok(charts.heartRate(SecurityUtils.currentUserId(), date));
    }

    @GetMapping("/charts/hr-dates")
    public ResponseEntity<List<String>> hrDates() {
        return ResponseEntity.ok(charts.hrDates(SecurityUtils.currentUserId()));
    }

    @GetMapping("/charts/workouts/{startTs}/hr")
    public ResponseEntity<List<Map<String, Object>>> workoutHr(
            @PathVariable long startTs,
            @RequestParam long endTs) {
        return ResponseEntity.ok(charts.workoutHr(SecurityUtils.currentUserId(), startTs, endTs));
    }
}
