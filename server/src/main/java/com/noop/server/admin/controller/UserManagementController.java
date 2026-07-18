package com.noop.server.admin.controller;

import com.noop.server.admin.dto.*;
import com.noop.server.admin.service.AuditLogService;
import com.noop.server.admin.service.UserManagementService;
import com.noop.server.common.AdminSecurityUtils;
import jakarta.servlet.http.HttpServletRequest;
import lombok.RequiredArgsConstructor;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.web.bind.annotation.*;

import java.util.Map;
import java.util.UUID;

/**
 * User lifecycle management endpoints — suspend, ban, unsuspend, soft-delete
 * (GDPR Art 17), hard delete, session revocation, password reset, and data
 * export (GDPR Art 20). All actions are audit-logged synchronously.
 */
@RestController
@RequestMapping("/api/v1/admin/users/{userId}")
@RequiredArgsConstructor
@PreAuthorize("hasAnyRole('SUPER_ADMIN','COMPLIANCE_OFFICER','SUPPORT_AGENT','READ_ONLY_AUDITOR')")
public class UserManagementController {

    private final UserManagementService userMgmtService;
    private final AuditLogService auditLogService;

    @GetMapping("/detail")
    public ResponseEntity<UserDetail> getUserDetail(@PathVariable UUID userId, HttpServletRequest request) {
        UserDetail detail = userMgmtService.getUserDetail(userId);
        auditSync("user.detail.view", userId, Map.of(), request);
        return ResponseEntity.ok(detail);
    }

    @PostMapping("/suspend")
    @PreAuthorize("hasAnyRole('SUPER_ADMIN','SUPPORT_AGENT')")
    public ResponseEntity<UserDetail> suspendUser(@PathVariable UUID userId,
                                                   @RequestBody UserActionRequest req,
                                                   HttpServletRequest request) {
        UserDetail detail = userMgmtService.suspendUser(userId, req.reason());
        auditSync("user.suspend", userId, Map.of("reason", req.reason()), request);
        return ResponseEntity.ok(detail);
    }

    @PostMapping("/ban")
    @PreAuthorize("hasAnyRole('SUPER_ADMIN','SUPPORT_AGENT')")
    public ResponseEntity<UserDetail> banUser(@PathVariable UUID userId,
                                               @RequestBody UserActionRequest req,
                                               HttpServletRequest request) {
        UserDetail detail = userMgmtService.banUser(userId, req.reason());
        auditSync("user.ban", userId, Map.of("reason", req.reason()), request);
        return ResponseEntity.ok(detail);
    }

    @PostMapping("/unsuspend")
    @PreAuthorize("hasAnyRole('SUPER_ADMIN','SUPPORT_AGENT')")
    public ResponseEntity<UserDetail> unsuspendUser(@PathVariable UUID userId, HttpServletRequest request) {
        UserDetail detail = userMgmtService.unsuspendUser(userId);
        auditSync("user.unsuspend", userId, Map.of(), request);
        return ResponseEntity.ok(detail);
    }

    @PostMapping("/delete")
    @PreAuthorize("hasRole('SUPER_ADMIN')")
    public ResponseEntity<UserDetail> softDeleteUser(@PathVariable UUID userId,
                                                      @RequestBody UserActionRequest req,
                                                      HttpServletRequest request) {
        UserDetail detail = userMgmtService.softDeleteUser(userId, req.reason());
        auditSync("user.soft_delete", userId, Map.of("reason", req.reason()), request);
        return ResponseEntity.ok(detail);
    }

    @DeleteMapping
    @PreAuthorize("hasRole('SUPER_ADMIN')")
    public ResponseEntity<Void> hardDeleteUser(@PathVariable UUID userId, HttpServletRequest request) {
        userMgmtService.hardDeleteUser(userId);
        auditSync("user.hard_delete", userId, Map.of(), request);
        return ResponseEntity.noContent().build();
    }

    @PostMapping("/revoke-sessions")
    @PreAuthorize("hasAnyRole('SUPER_ADMIN','SUPPORT_AGENT')")
    public ResponseEntity<SessionRevocationResponse> revokeSessions(@PathVariable UUID userId, HttpServletRequest request) {
        int count = userMgmtService.revokeAllSessions(userId);
        auditSync("user.revoke_sessions", userId, Map.of("revokedCount", count), request);
        return ResponseEntity.ok(new SessionRevocationResponse(count));
    }

    @PostMapping("/reset-password")
    @PreAuthorize("hasAnyRole('SUPER_ADMIN','SUPPORT_AGENT')")
    public ResponseEntity<UserDetail> resetPassword(@PathVariable UUID userId,
                                                      @RequestBody UserActionRequest req,
                                                      HttpServletRequest request) {
        UserDetail detail = userMgmtService.resetPassword(userId, req.newPassword());
        auditSync("user.reset_password", userId, Map.of(), request);
        return ResponseEntity.ok(detail);
    }

    @GetMapping("/export")
    @PreAuthorize("hasAnyRole('SUPER_ADMIN','COMPLIANCE_OFFICER')")
    public ResponseEntity<DataExportResponse> exportUserData(@PathVariable UUID userId, HttpServletRequest request) {
        DataExportResponse export = userMgmtService.exportUserData(userId);
        auditSync("user.data.export", userId, Map.of("totalRows", export.totalRows(), "tablesExported", export.tablesExported()), request);
        return ResponseEntity.ok(export);
    }

    @GetMapping("/export/download")
    @PreAuthorize("hasAnyRole('SUPER_ADMIN','COMPLIANCE_OFFICER')")
    public ResponseEntity<byte[]> downloadUserData(@PathVariable UUID userId, HttpServletRequest request) {
        DataExportResponse export = userMgmtService.exportUserData(userId);
        auditSync("user.data.export.download", userId, Map.of("totalRows", export.totalRows()), request);
        try {
            String json = new com.fasterxml.jackson.databind.ObjectMapper()
                    .writerWithDefaultPrettyPrinter()
                    .writeValueAsString(export.data());
            byte[] bytes = json.getBytes(java.nio.charset.StandardCharsets.UTF_8);
            return ResponseEntity.ok()
                    .header(HttpHeaders.CONTENT_DISPOSITION, "attachment; filename=noop-export-" + userId + ".json")
                    .contentType(MediaType.APPLICATION_JSON)
                    .body(bytes);
        } catch (com.fasterxml.jackson.core.JsonProcessingException e) {
            throw new RuntimeException("Failed to serialize export data", e);
        }
    }

    private void auditSync(String action, UUID userId, Map<String, Object> metadata, HttpServletRequest request) {
        auditLogService.logAdminActionSync(
                AdminSecurityUtils.currentAdminId(), null,
                action, "USER", userId.toString(),
                metadata,
                request.getRemoteAddr(), request.getHeader("User-Agent"));
    }
}
