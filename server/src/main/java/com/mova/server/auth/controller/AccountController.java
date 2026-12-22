package com.mova.server.auth.controller;

import com.mova.server.auth.dto.AccountInfoResponse;
import com.mova.server.auth.service.AccountService;
import com.mova.server.common.SecurityUtils;
import lombok.RequiredArgsConstructor;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.Map;
import java.util.UUID;

/**
 * User-initiated account endpoints. {@code GET} serves the unified "You"
 * screen; {@code DELETE} is the self-service counterpart to the admin
 * user-management endpoints:
 *
 * <ul>
 *   <li>{@code GET /api/v1/account} — account info + sign-in provider
 *       visibility (unified-profile spec §3.1): email, display name, email
 *       verification state, linked OAuth providers, and whether a password
 *       credential exists.</li>
 *   <li>{@code DELETE /api/v1/account} — GDPR Art. 17 / CCPA right to erasure.
 *       Soft-deletes the authenticated user's account (anonymizes PII, revokes
 *       all sessions, schedules hard deletion of all data rows + the per-tenant
 *       encryption DEK). Deleting the DEK is a cryptographic erasure path: any
 *       surviving encrypted payloads become permanently unreadable.</li>
 * </ul>
 *
 * <p>Requires a valid user access token (the {@code anyRequest().authenticated()}
 * rule in {@code SecurityConfig}); the acting user id comes from the JWT.
 */
@RestController
@RequestMapping("/api/v1/account")
@RequiredArgsConstructor
public class AccountController {

    private final AccountService accountService;

    @GetMapping
    public ResponseEntity<AccountInfoResponse> getAccount() {
        UUID userId = SecurityUtils.currentUserId();
        return ResponseEntity.ok(accountService.getAccountInfo(userId));
    }

    @DeleteMapping
    public ResponseEntity<Map<String, String>> deleteAccount() {
        UUID userId = SecurityUtils.currentUserId();
        accountService.softDeleteSelf(userId, "user-initiated");
        return ResponseEntity.ok(Map.of(
                "status", "DELETED",
                "message", "Account scheduled for deletion. PII anonymized and sessions revoked."));
    }
}
