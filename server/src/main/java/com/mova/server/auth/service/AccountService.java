package com.mova.server.auth.service;

import com.mova.server.admin.dto.UserDetail;
import com.mova.server.admin.service.UserManagementService;
import com.mova.server.auth.dto.AccountInfoResponse;
import com.mova.server.auth.entity.OAuthConnection;
import com.mova.server.auth.entity.UserAccount;
import com.mova.server.auth.repository.OAuthConnectionRepository;
import com.mova.server.auth.repository.UserAccountRepository;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.sql.Timestamp;
import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Self-service account lifecycle for the authenticated user (the user-initiated
 * counterpart to the admin user-management path).
 *
 * <p>{@link #softDeleteSelf(UUID, String)} performs GDPR Art. 17 / CCPA right to
 * erasure: it delegates PII anonymization + session revocation to
 * {@link UserManagementService#softDeleteUser(UUID, String)} and additionally
 * deletes the user's per-tenant envelope-encryption DEK. Deleting the DEK is a
 * cryptographic erasure path — any encrypted biometric payloads that survive in
 * a backup become permanently unreadable because the key to decrypt them is gone.
 */
@Service
@RequiredArgsConstructor
@Slf4j
public class AccountService {

    private final UserManagementService userManagement;
    private final JdbcTemplate jdbc;
    private final UserAccountRepository userRepo;
    private final OAuthConnectionRepository oauthRepo;

    /**
     * {@code GET /api/v1/account} — account info plus sign-in provider
     * visibility (unified-profile spec §3.1). {@code providers} is the
     * distinct, sorted set of linked {@code oauth_connection} providers;
     * {@code hasPassword} reflects a password credential existing at all.
     */
    public AccountInfoResponse getAccountInfo(UUID userId) {
        UserAccount user = userRepo.findById(userId)
                .orElseThrow(() -> new IllegalArgumentException("User not found: " + userId));
        List<String> providers = oauthRepo.findByUserId(userId).stream()
                .map(OAuthConnection::getProvider)
                .distinct()
                .sorted()
                .toList();
        return new AccountInfoResponse(
                user.getEmail(),
                user.getDisplayName(),
                user.getEmailVerifiedAt() != null,
                providers,
                user.getPasswordHash() != null);
    }

    @Transactional
    public UserDetail softDeleteSelf(UUID userId, String reason) {
        UserDetail detail = userManagement.softDeleteUser(userId, reason);
        // Cryptographic erasure: drop the user's DEK so any surviving encrypted
        // payloads become permanently unreadable. ON DELETE CASCADE on
        // user_encryption_key.user_id would also remove it on hard delete, but we
        // do it explicitly here so the protection applies during the soft-delete
        // grace window too.
        int keysDeleted = jdbc.update(
                "DELETE FROM user_encryption_key WHERE user_id = ?", userId);
        log.info("User {} self-deleted account (reason={}); {} DEK(s) removed",
                userId, reason, keysDeleted);
        // Audit log entry with actorType=USER (the admin path uses actorType=ADMIN).
        jdbc.update(
                "INSERT INTO audit_log (actor_type, actor_id, action, target_type, target_id, metadata, created_at) "
                        + "VALUES ('USER', ?, 'USER_SELF_DELETE', 'user', ?, ?::jsonb, ?)",
                userId, userId.toString(),
                "{\"reason\":\"" + reason + "\"}", Timestamp.from(Instant.now()));
        return detail;
    }
}

