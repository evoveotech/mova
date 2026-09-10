package com.noop.server.admin.controller;

import com.noop.server.admin.dto.AdminAccountInfo;
import com.noop.server.admin.dto.CreateAdminRequest;
import com.noop.server.admin.service.AdminAuthService;
import com.noop.server.admin.service.AuditLogService;
import com.noop.server.common.AdminSecurityUtils;
import jakarta.servlet.http.HttpServletRequest;
import lombok.RequiredArgsConstructor;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.web.bind.annotation.*;

import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Admin account management — create, list, deactivate, reactivate.
 * Only SUPER_ADMIN role can access these endpoints.
 */
@RestController
@RequestMapping("/api/v1/admin/manage")
@RequiredArgsConstructor
@PreAuthorize("hasRole('SUPER_ADMIN')")
public class AdminManagementController {

    private final AdminAuthService adminAuthService;
    private final AuditLogService auditLogService;

    @GetMapping
    public ResponseEntity<List<AdminAccountInfo>> listAdmins(HttpServletRequest request) {
        List<AdminAccountInfo> admins = adminAuthService.listAdmins();
        auditLogService.logAdminAction(
                AdminSecurityUtils.currentAdminId(), null,
                "admin.list", "ADMIN", null, Map.of("count", admins.size()),
                request.getRemoteAddr(), request.getHeader("User-Agent"));
        return ResponseEntity.ok(admins);
    }

    @PostMapping
    public ResponseEntity<AdminAccountInfo> createAdmin(@RequestBody CreateAdminRequest req,
                                                         HttpServletRequest request) {
        AdminAccountInfo created = adminAuthService.createAdmin(req.email(), req.password(), req.displayName(), req.role());
        auditLogService.logAdminActionSync(
                AdminSecurityUtils.currentAdminId(), null,
                "admin.create", "ADMIN", created.id().toString(),
                Map.of("email", req.email(), "role", req.role()),
                request.getRemoteAddr(), request.getHeader("User-Agent"));
        return ResponseEntity.ok(created);
    }

    @PostMapping("/{adminId}/deactivate")
    public ResponseEntity<AdminAccountInfo> deactivateAdmin(@PathVariable UUID adminId, HttpServletRequest request) {
        AdminAccountInfo result = adminAuthService.deactivateAdmin(adminId);
        auditLogService.logAdminActionSync(
                AdminSecurityUtils.currentAdminId(), null,
                "admin.deactivate", "ADMIN", adminId.toString(), Map.of(),
                request.getRemoteAddr(), request.getHeader("User-Agent"));
        return ResponseEntity.ok(result);
    }

    @PostMapping("/{adminId}/reactivate")
    public ResponseEntity<AdminAccountInfo> reactivateAdmin(@PathVariable UUID adminId, HttpServletRequest request) {
        AdminAccountInfo result = adminAuthService.reactivateAdmin(adminId);
        auditLogService.logAdminActionSync(
                AdminSecurityUtils.currentAdminId(), null,
                "admin.reactivate", "ADMIN", adminId.toString(), Map.of(),
                request.getRemoteAddr(), request.getHeader("User-Agent"));
        return ResponseEntity.ok(result);
    }
}
