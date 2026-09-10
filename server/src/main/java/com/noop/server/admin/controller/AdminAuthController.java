package com.noop.server.admin.controller;

import com.noop.server.admin.dto.AdminAuthResponse;
import com.noop.server.admin.dto.AdminInfo;
import com.noop.server.admin.dto.AdminLoginRequest;
import com.noop.server.admin.service.AdminAuthService;
import com.noop.server.common.AdminSecurityUtils;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/api/v1/admin/auth")
@RequiredArgsConstructor
public class AdminAuthController {

    private final AdminAuthService adminAuthService;

    @PostMapping("/login")
    public ResponseEntity<AdminAuthResponse> login(@Valid @RequestBody AdminLoginRequest req) {
        return ResponseEntity.ok(adminAuthService.login(req));
    }

    @GetMapping("/me")
    @PreAuthorize("hasAnyRole('SUPER_ADMIN','COMPLIANCE_OFFICER','SUPPORT_AGENT','READ_ONLY_AUDITOR')")
    public ResponseEntity<AdminInfo> me() {
        return ResponseEntity.ok(adminAuthService.getCurrentAdmin(AdminSecurityUtils.currentAdminId()));
    }
}
