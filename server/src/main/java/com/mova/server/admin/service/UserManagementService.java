package com.mova.server.admin.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.mova.server.admin.dto.DataExportResponse;
import com.mova.server.admin.dto.UserActionRequest;
import com.mova.server.admin.dto.UserDetail;
import com.mova.server.auth.entity.RefreshToken;
import com.mova.server.auth.entity.UserAccount;
import com.mova.server.auth.repository.RefreshTokenRepository;
import com.mova.server.auth.repository.UserAccountRepository;
import com.mova.server.security.crypto.EnvelopeEncryptionService;
import com.mova.server.sync.registry.TableRegistry;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.util.*;

@Service
@RequiredArgsConstructor
@Slf4j
public class UserManagementService {

    private final UserAccountRepository userRepo;
    private final RefreshTokenRepository refreshRepo;
    private final PasswordEncoder passwordEncoder;
    private final JdbcTemplate jdbc;
    private final TableRegistry registry;
    private final EnvelopeEncryptionService envelope;
    private final ObjectMapper objectMapper;

    public UserDetail getUserDetail(UUID userId) {
        UserAccount user = userRepo.findById(userId)
                .orElseThrow(() -> new IllegalArgumentException("User not found: " + userId));
        return toUserDetail(user);
    }

    @Transactional
    public UserDetail suspendUser(UUID userId, String reason) {
        UserAccount user = userRepo.findById(userId)
                .orElseThrow(() -> new IllegalArgumentException("User not found: " + userId));
        if ("DELETED".equals(user.getStatus())) {
            throw new IllegalArgumentException("Cannot suspend a deleted user");
        }
        user.setStatus("SUSPENDED");
        user.setSuspendedAt(Instant.now());
        user.setSuspendedReason(reason);
        userRepo.save(user);
        // Revoke all sessions
        revokeAllSessions(userId);
        return toUserDetail(user);
    }

    @Transactional
    public UserDetail banUser(UUID userId, String reason) {
        UserAccount user = userRepo.findById(userId)
                .orElseThrow(() -> new IllegalArgumentException("User not found: " + userId));
        if ("DELETED".equals(user.getStatus())) {
            throw new IllegalArgumentException("Cannot ban a deleted user");
        }
        user.setStatus("BANNED");
        user.setSuspendedAt(Instant.now());
        user.setSuspendedReason(reason);
        userRepo.save(user);
        revokeAllSessions(userId);
        return toUserDetail(user);
    }

    @Transactional
    public UserDetail unsuspendUser(UUID userId) {
        UserAccount user = userRepo.findById(userId)
                .orElseThrow(() -> new IllegalArgumentException("User not found: " + userId));
        if ("DELETED".equals(user.getStatus())) {
            throw new IllegalArgumentException("Cannot unsuspend a deleted user");
        }
        user.setStatus("ACTIVE");
        user.setSuspendedAt(null);
        user.setSuspendedReason(null);
        userRepo.save(user);
        return toUserDetail(user);
    }

    /**
     * GDPR Art 17 — Right to erasure.
     * Soft-delete: marks user as DELETED, anonymizes PII, revokes sessions.
     * Hard delete of health data is done via a separate scheduled job after
     * the legal hold period (30 days default) expires.
     */
    @Transactional
    public UserDetail softDeleteUser(UUID userId, String reason) {
        UserAccount user = userRepo.findById(userId)
                .orElseThrow(() -> new IllegalArgumentException("User not found: " + userId));
        user.setStatus("DELETED");
        user.setDeletedAt(Instant.now());
        // Anonymize PII (GDPR requirement — email must not be recoverable)
        user.setEmail("deleted-" + userId + "@erased.mova.app");
        user.setDisplayName(null);
        user.setPasswordHash(null);
        user.setSuspendedReason(reason);
        userRepo.save(user);
        // Revoke all sessions
        revokeAllSessions(userId);
        return toUserDetail(user);
    }

    /**
     * Hard delete — permanently remove user and all associated data.
     * This is the actual DELETE from user_account, which cascades to all
     * per-user tables via ON DELETE CASCADE foreign keys.
     * Use only after the legal hold period has expired.
     */
    @Transactional
    public void hardDeleteUser(UUID userId) {
        UserAccount user = userRepo.findById(userId)
                .orElseThrow(() -> new IllegalArgumentException("User not found: " + userId));
        if (!"DELETED".equals(user.getStatus())) {
            throw new IllegalArgumentException("User must be soft-deleted before hard delete");
        }
        // ON DELETE CASCADE on all user_id FKs will remove all health data
        userRepo.delete(user);
    }

    @Transactional
    public int revokeAllSessions(UUID userId) {
        List<RefreshToken> tokens = refreshRepo.findByUserId(userId);
        int count = 0;
        for (RefreshToken token : tokens) {
            if (!token.isRevoked()) {
                token.setRevoked(true);
                refreshRepo.save(token);
                count++;
            }
        }
        return count;
    }

    @Transactional
    public UserDetail resetPassword(UUID userId, String newPassword) {
        UserAccount user = userRepo.findById(userId)
                .orElseThrow(() -> new IllegalArgumentException("User not found: " + userId));
        if ("DELETED".equals(user.getStatus())) {
            throw new IllegalArgumentException("Cannot reset password for a deleted user");
        }
        user.setPasswordHash(passwordEncoder.encode(newPassword));
        userRepo.save(user);
        // Revoke all sessions — user must log in again with new password
        revokeAllSessions(userId);
        return toUserDetail(user);
    }

    /**
     * GDPR Art 20 — Right to data portability.
     * Exports all user data in JSON format with all tables nested.
     */
    public DataExportResponse exportUserData(UUID userId) {
        UserAccount user = userRepo.findById(userId)
                .orElseThrow(() -> new IllegalArgumentException("User not found: " + userId));

        Map<String, Object> export = new LinkedHashMap<>();
        export.put("user", Map.of(
                "id", user.getId().toString(),
                "email", user.getEmail() != null ? user.getEmail() : "(anonymized)",
                "displayName", user.getDisplayName() != null ? user.getDisplayName() : "",
                "status", user.getStatus(),
                "createdAt", user.getCreatedAt() != null ? user.getCreatedAt().toString() : ""
        ));

        Map<String, Long> tableCounts = new LinkedHashMap<>();
        Map<String, List<Map<String, Object>>> tableData = new LinkedHashMap<>();

        for (String table : registry.tableNames()) {
            try {
                Long count = jdbc.queryForObject(
                        "SELECT COUNT(*) FROM " + table + " WHERE user_id = ?", Long.class, userId);
                long c = count != null ? count : 0;
                tableCounts.put(table, c);
                if (c > 0) {
                    TableRegistry.TableDescriptor desc = registry.get(table);
                    List<String> cols = new ArrayList<>(desc.columns());
                    cols.add("server_updated_at");
                    String sql = "SELECT " + String.join(", ", cols) + " FROM " + table +
                            " WHERE user_id = ? ORDER BY server_updated_at ASC LIMIT 10000";
                    List<Map<String, Object>> rows = jdbc.queryForList(sql, userId);
                    tableData.put(table, rows);
                }
            } catch (Exception e) {
                log.warn("Failed to export table {} for user {}: {}", table, userId, e.getMessage());
                tableCounts.put(table, 0L);
            }
        }

        export.put("tableCounts", tableCounts);
        export.put("data", tableData);

        // Unified profile (V18): a single envelope-encrypted document, not a
        // sync table — include it DECRYPTED (same treatment as the BYTEA
        // payloads SyncService decrypts on pull; the export must show the
        // document, not ciphertext). A soft-deleted user's DEK is already gone,
        // in which case decryption fails and the profile is simply omitted —
        // cryptographic erasure working as intended.
        try {
            byte[] ct = jdbc.query(
                    "SELECT payload_encrypted FROM user_profile WHERE user_id = ?",
                    rs -> rs.next() ? rs.getBytes("payload_encrypted") : null,
                    userId);
            if (ct != null) {
                export.put("profile",
                        objectMapper.readValue(envelope.decrypt(userId, ct), Map.class));
                tableCounts.put("user_profile", 1L);
            }
        } catch (Exception e) {
            log.warn("Failed to export user_profile for user {}: {}", userId, e.getMessage());
        }

        export.put("exportedAt", Instant.now().toString());

        long totalRows = tableCounts.values().stream().mapToLong(Long::longValue).sum();
        return new DataExportResponse(export, totalRows, tableCounts.size());
    }

    private UserDetail toUserDetail(UserAccount user) {
        return new UserDetail(
                user.getId(),
                user.getEmail(),
                user.getDisplayName(),
                user.getStatus(),
                user.getDeletedAt(),
                user.getSuspendedAt(),
                user.getSuspendedReason(),
                user.getCreatedAt(),
                user.getUpdatedAt()
        );
    }
}
