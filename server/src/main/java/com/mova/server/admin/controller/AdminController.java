package com.noop.server.admin.controller;

import com.noop.server.admin.dto.*;
import com.noop.server.admin.entity.AuditLogEntry;
import com.noop.server.admin.service.AdminService;
import com.noop.server.admin.service.AuditLogService;
import com.noop.server.common.AdminSecurityUtils;
import com.noop.server.sync.registry.TableRegistry;
import jakarta.servlet.http.HttpServletRequest;
import lombok.RequiredArgsConstructor;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.PageRequest;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.web.bind.annotation.*;

import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;

@RestController
@RequestMapping("/api/v1/admin")
@RequiredArgsConstructor
@PreAuthorize("hasAnyRole('SUPER_ADMIN','COMPLIANCE_OFFICER','SUPPORT_AGENT','READ_ONLY_AUDITOR')")
public class AdminController {

    private final AdminService adminService;
    private final AuditLogService auditLogService;
    private final TableRegistry registry;

    @GetMapping("/dashboard")
    public ResponseEntity<DashboardResponse> dashboard(HttpServletRequest request) {
        DashboardResponse resp = adminService.getDashboard();
        auditLogService.logAdminAction(
                AdminSecurityUtils.currentAdminId(), null,
                "dashboard.view", "SYSTEM", null,
                Map.of("totalUsers", resp.totalUsers(), "totalRows", resp.totalRows()),
                request.getRemoteAddr(), request.getHeader("User-Agent"));
        return ResponseEntity.ok(resp);
    }

    @GetMapping("/users")
    public ResponseEntity<List<UserSummary>> listUsers(HttpServletRequest request) {
        List<UserSummary> users = adminService.getAllUsers();
        auditLogService.logAdminAction(
                AdminSecurityUtils.currentAdminId(), null,
                "users.list", "SYSTEM", null, Map.of("count", users.size()),
                request.getRemoteAddr(), request.getHeader("User-Agent"));
        return ResponseEntity.ok(users);
    }

    @GetMapping("/users/search")
    public ResponseEntity<List<UserSummary>> searchUsers(@RequestParam String q, HttpServletRequest request) {
        List<UserSummary> users = adminService.searchUsers(q);
        auditLogService.logAdminAction(
                AdminSecurityUtils.currentAdminId(), null,
                "users.search", "SYSTEM", null, Map.of("query", q, "resultCount", users.size()),
                request.getRemoteAddr(), request.getHeader("User-Agent"));
        return ResponseEntity.ok(users);
    }

    @GetMapping("/users/{userId}")
    public ResponseEntity<UserSummary> getUser(@PathVariable UUID userId, HttpServletRequest request) {
        UserSummary user = adminService.getUser(userId);
        auditLogService.logAdminAction(
                AdminSecurityUtils.currentAdminId(), null,
                "user.view", "USER", userId.toString(), Map.of(),
                request.getRemoteAddr(), request.getHeader("User-Agent"));
        return ResponseEntity.ok(user);
    }

    @GetMapping("/users/{userId}/data")
    public ResponseEntity<List<TableDataResponse>> userDataSummary(@PathVariable UUID userId,
                                                                    HttpServletRequest request) {
        List<TableDataResponse> data = adminService.getUserDataSummary(userId);
        auditLogService.logAdminAction(
                AdminSecurityUtils.currentAdminId(), null,
                "user.data.summary", "USER", userId.toString(), Map.of("tablesWithData", data.size()),
                request.getRemoteAddr(), request.getHeader("User-Agent"));
        return ResponseEntity.ok(data);
    }

    @GetMapping("/users/{userId}/data/{tableName}")
    public ResponseEntity<TableDataResponse> getTableData(
            @PathVariable UUID userId,
            @PathVariable String tableName,
            @RequestParam(defaultValue = "0") int page,
            @RequestParam(defaultValue = "50") int pageSize,
            HttpServletRequest request) {
        TableDataResponse data = adminService.getTableData(userId, tableName, page, pageSize);
        auditLogService.logAdminAction(
                AdminSecurityUtils.currentAdminId(), null,
                "user.data.view", "USER", userId.toString(),
                Map.of("table", tableName, "page", page, "pageSize", pageSize),
                request.getRemoteAddr(), request.getHeader("User-Agent"));
        return ResponseEntity.ok(data);
    }

    @GetMapping("/tables")
    public ResponseEntity<Set<String>> listTables() {
        return ResponseEntity.ok(registry.tableNames());
    }

    // == Audit log viewer ==

    @GetMapping("/audit")
    @PreAuthorize("hasAnyRole('SUPER_ADMIN','COMPLIANCE_OFFICER','READ_ONLY_AUDITOR')")
    public ResponseEntity<Page<AuditLogEntry>> getAuditLog(
            @RequestParam(defaultValue = "0") int page,
            @RequestParam(defaultValue = "50") int size,
            @RequestParam(required = false) String action,
            @RequestParam(required = false) UUID actorId,
            @RequestParam(required = false) String targetType,
            @RequestParam(required = false) String targetId,
            HttpServletRequest request) {
        PageRequest pageRequest = PageRequest.of(page, size);
        Page<AuditLogEntry> result;
        if (action != null) {
            result = auditLogService.getAuditLogByAction(action, pageRequest);
        } else if (actorId != null) {
            result = auditLogService.getAuditLogByActor(actorId, pageRequest);
        } else if (targetType != null && targetId != null) {
            result = auditLogService.getAuditLogByTarget(targetType, targetId, pageRequest);
        } else {
            result = auditLogService.getAuditLog(pageRequest);
        }
        auditLogService.logAdminAction(
                AdminSecurityUtils.currentAdminId(), null,
                "audit.view", "SYSTEM", null,
                Map.of("filters", java.util.stream.Stream.of(
                        action, actorId != null ? actorId.toString() : null, targetType, targetId
                ).filter(Objects::nonNull).toList()),
                request.getRemoteAddr(), request.getHeader("User-Agent"));
        return ResponseEntity.ok(result);
    }
}
