package com.noop.server.admin.service;

import com.noop.server.admin.dto.AdminAccountInfo;
import com.noop.server.admin.dto.AdminAuthResponse;
import com.noop.server.admin.dto.AdminInfo;
import com.noop.server.admin.dto.AdminLoginRequest;
import com.noop.server.admin.entity.AdminAccount;
import com.noop.server.admin.repository.AdminAccountRepository;
import com.noop.server.admin.repository.AdminRoleAssignmentRepository;
import lombok.RequiredArgsConstructor;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Duration;
import java.time.Instant;
import java.util.List;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ConcurrentMap;

@Service
@RequiredArgsConstructor
public class AdminAuthService {

    private final AdminAccountRepository adminRepo;
    private final AdminRoleAssignmentRepository roleRepo;
    private final PasswordEncoder passwordEncoder;
    private final AdminJwtService adminJwtService;

    @Value("${noop.admin.login-rate-limit-max:5}")
    private int loginRateLimitMax;

    @Value("${noop.admin.login-rate-limit-window-minutes:5}")
    private int loginRateLimitWindowMinutes;

    private final ConcurrentMap<String, LoginAttemptTracker> loginAttempts = new ConcurrentHashMap<>();

    @Transactional
    public AdminAuthResponse login(AdminLoginRequest req) {
        String key = req.email().toLowerCase();
        LoginAttemptTracker tracker = loginAttempts.computeIfAbsent(key, k -> new LoginAttemptTracker(loginRateLimitMax, Duration.ofMinutes(loginRateLimitWindowMinutes)));
        if (!tracker.tryConsume()) {
            throw new IllegalArgumentException("Too many login attempts. Try again in " + loginRateLimitWindowMinutes + " minutes.");
        }
        AdminAccount admin = adminRepo.findByEmail(req.email())
                .orElseThrow(() -> new IllegalArgumentException("Invalid credentials"));
        if (!"ACTIVE".equals(admin.getStatus())) {
            throw new IllegalArgumentException("Admin account is " + admin.getStatus().toLowerCase());
        }
        if (!passwordEncoder.matches(req.password(), admin.getPasswordHash())) {
            throw new IllegalArgumentException("Invalid credentials");
        }
        tracker.reset();
        admin.setLastLoginAt(Instant.now());
        adminRepo.save(admin);

        List<String> roles = roleRepo.findRoleNamesByAdminId(admin.getId());
        if (roles.isEmpty()) roles = List.of("READ_ONLY_AUDITOR"); // fail-safe minimum

        String token = adminJwtService.generateAccessToken(admin.getId(), admin.getEmail(), roles);
        return new AdminAuthResponse(admin.getId(), admin.getEmail(), admin.getDisplayName(), roles, token);
    }

    public AdminInfo getCurrentAdmin(UUID adminId) {
        AdminAccount admin = adminRepo.findById(adminId)
                .orElseThrow(() -> new IllegalArgumentException("Admin not found"));
        List<String> roles = roleRepo.findRoleNamesByAdminId(adminId);
        return new AdminInfo(admin.getId(), admin.getEmail(), admin.getDisplayName(),
                admin.getStatus(), roles, admin.getLastLoginAt(), admin.getCreatedAt());
    }

    /**
     * Bootstrap a super-admin account if none exists. Called on startup
     * when ADMIN_BOOTSTRAP_EMAIL and ADMIN_BOOTSTRAP_PASSWORD env vars are set.
     */
    @Transactional
    public void bootstrapSuperAdmin(String email, String password, String displayName) {
        if (adminRepo.existsByEmail(email)) return;
        AdminAccount admin = AdminAccount.builder()
                .email(email)
                .passwordHash(passwordEncoder.encode(password))
                .displayName(displayName != null ? displayName : "Super Admin")
                .status("ACTIVE")
                .build();
        admin = adminRepo.save(admin);
        // Assign SUPER_ADMIN role
        com.noop.server.admin.entity.AdminRoleAssignment assignment =
                com.noop.server.admin.entity.AdminRoleAssignment.builder()
                        .adminId(admin.getId())
                        .roleName("SUPER_ADMIN")
                        .build();
        roleRepo.save(assignment);
    }

    /**
     * Create a new admin account. Only SUPER_ADMIN can call this.
     * Roles: SUPER_ADMIN, COMPLIANCE_OFFICER, SUPPORT_AGENT, READ_ONLY_AUDITOR
     */
    @Transactional
    public AdminAccountInfo createAdmin(String email, String password, String displayName, String role) {
        if (adminRepo.existsByEmail(email)) {
            throw new IllegalArgumentException("Admin account already exists: " + email);
        }
        if (password == null || password.length() < 8) {
            throw new IllegalArgumentException("Password must be at least 8 characters");
        }
        Set<String> validRoles = Set.of("SUPER_ADMIN", "COMPLIANCE_OFFICER", "SUPPORT_AGENT", "READ_ONLY_AUDITOR");
        String assignedRole = (role == null || role.isBlank()) ? "READ_ONLY_AUDITOR" : role.toUpperCase();
        if (!validRoles.contains(assignedRole)) {
            throw new IllegalArgumentException("Invalid role: " + role + ". Valid: " + validRoles);
        }
        AdminAccount admin = AdminAccount.builder()
                .email(email)
                .passwordHash(passwordEncoder.encode(password))
                .displayName(displayName != null ? displayName : email)
                .status("ACTIVE")
                .build();
        admin = adminRepo.save(admin);
        com.noop.server.admin.entity.AdminRoleAssignment assignment =
                com.noop.server.admin.entity.AdminRoleAssignment.builder()
                        .adminId(admin.getId())
                        .roleName(assignedRole)
                        .build();
        roleRepo.save(assignment);
        return new AdminAccountInfo(admin.getId(), admin.getEmail(), admin.getDisplayName(),
                admin.getStatus(), List.of(assignedRole), admin.getLastLoginAt(), admin.getCreatedAt());
    }

    /**
     * List all admin accounts.
     */
    public List<AdminAccountInfo> listAdmins() {
        List<AdminAccount> admins = adminRepo.findAll();
        return admins.stream().map(a -> {
            List<String> roles = roleRepo.findRoleNamesByAdminId(a.getId());
            return new AdminAccountInfo(a.getId(), a.getEmail(), a.getDisplayName(),
                    a.getStatus(), roles, a.getLastLoginAt(), a.getCreatedAt());
        }).toList();
    }

    /**
     * Deactivate an admin account (cannot delete — audit trail must be preserved).
     */
    @Transactional
    public AdminAccountInfo deactivateAdmin(UUID adminId) {
        AdminAccount admin = adminRepo.findById(adminId)
                .orElseThrow(() -> new IllegalArgumentException("Admin not found: " + adminId));
        admin.setStatus("DISABLED");
        adminRepo.save(admin);
        List<String> roles = roleRepo.findRoleNamesByAdminId(adminId);
        return new AdminAccountInfo(admin.getId(), admin.getEmail(), admin.getDisplayName(),
                admin.getStatus(), roles, admin.getLastLoginAt(), admin.getCreatedAt());
    }

    /**
     * Reactivate a disabled admin account.
     */
    @Transactional
    public AdminAccountInfo reactivateAdmin(UUID adminId) {
        AdminAccount admin = adminRepo.findById(adminId)
                .orElseThrow(() -> new IllegalArgumentException("Admin not found: " + adminId));
        admin.setStatus("ACTIVE");
        adminRepo.save(admin);
        List<String> roles = roleRepo.findRoleNamesByAdminId(adminId);
        return new AdminAccountInfo(admin.getId(), admin.getEmail(), admin.getDisplayName(),
                admin.getStatus(), roles, admin.getLastLoginAt(), admin.getCreatedAt());
    }

    private static class LoginAttemptTracker {
        private final int maxAttempts;
        private final Duration window;
        private int attempts;
        private Instant windowStart;

        LoginAttemptTracker(int maxAttempts, Duration window) {
            this.maxAttempts = maxAttempts;
            this.window = window;
            this.attempts = 0;
            this.windowStart = Instant.now();
        }

        synchronized boolean tryConsume() {
            Instant now = Instant.now();
            if (Duration.between(windowStart, now).compareTo(window) >= 0) {
                attempts = 0;
                windowStart = now;
            }
            if (attempts >= maxAttempts) {
                return false;
            }
            attempts++;
            return true;
        }

        synchronized void reset() {
            attempts = 0;
            windowStart = Instant.now();
        }
    }
}
