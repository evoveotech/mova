package com.mova.server.auth;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.mova.server.BaseIntegrationTest;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;

import java.util.List;
import java.util.Map;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * Integration tests for the user-initiated right-to-erasure endpoint
 * ({@code DELETE /api/v1/account}). Proves GDPR Art. 17 behavior:
 * <ul>
 *   <li>Account becomes {@code DELETED}.</li>
 *   <li>PII (email) is anonymized to {@code deleted-<uuid>@erased.mova.app}.</li>
 *   <li>All sessions (refresh tokens) are revoked.</li>
 *   <li>A {@code USER}-actor audit row is written.</li>
 *   <li>The per-user envelope-encryption DEK is removed (cryptographic erasure).</li>
 *   <li>A second deletion is safe (idempotent — does not throw).</li>
 * </ul>
 */
@AutoConfigureMockMvc
class AccountApiTest extends BaseIntegrationTest {

    @Autowired MockMvc mvc;
    @Autowired ObjectMapper json;
    @Autowired JdbcTemplate jdbc;

    private String[] registerAndGetTokens(String email) throws Exception {
        String body = json.writeValueAsString(Map.of("email", email, "password", "supersecret",
                "acceptedTermsVersion", "2.1",
                "acceptedPrivacyVersion", "1.0",
                "ageAttested", true));
        MvcResult result = mvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isOk()).andReturn();
        var root = json.readTree(result.getResponse().getContentAsString());
        return new String[]{root.get("accessToken").asText(), root.get("refreshToken").asText()};
    }

    @Test
    void deleteAccount_softDeletes_anonymizesPii_revokesSessions_writesAudit_removesDek() throws Exception {
        String[] tokens = registerAndGetTokens("erase-me@mova.app");
        String accessToken = tokens[0];
        String refreshToken = tokens[1];
        UUID userId = jdbc.queryForObject(
                "SELECT id FROM user_account WHERE email = 'erase-me@mova.app'", UUID.class);

        // Insert a DEK so we can prove it gets removed.
        jdbc.update("INSERT INTO user_encryption_key (user_id, wrapped_dek, dek_iv, kek_version, created_at) " +
                "VALUES (?, decode('00112233445566778899aabbccddeeff', 'hex'), " +
                "decode('ffeeddccbbaa99887766554433221100', 'hex'), 1, now())", userId);

        // Call DELETE /api/v1/account with the user's access token.
        mvc.perform(delete("/api/v1/account")
                        .header("Authorization", "Bearer " + accessToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("DELETED"));

        // 1. Account status is DELETED.
        String status = jdbc.queryForObject(
                "SELECT status FROM user_account WHERE id = ?", String.class, userId);
        assertEquals("DELETED", status);

        // 2. PII is anonymized.
        String email = jdbc.queryForObject(
                "SELECT email FROM user_account WHERE id = ?", String.class, userId);
        assertTrue(email.startsWith("deleted-") && email.endsWith("@erased.mova.app"),
                "email must be anonymized, got: " + email);

        // 3. Sessions are revoked (refresh token no longer works).
        mvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of("refreshToken", refreshToken))))
                .andExpect(status().is4xxClientError());

        // 4. Audit row with actor_type=USER is written.
        List<Map<String, Object>> auditRows = jdbc.queryForList(
                "SELECT actor_type, action, target_type, target_id FROM audit_log " +
                "WHERE actor_type = 'USER' AND action = 'USER_SELF_DELETE' AND target_id = ?",
                userId.toString());
        assertEquals(1, auditRows.size(), "exactly one USER self-delete audit row expected");

        // 5. DEK is removed (cryptographic erasure).
        Long dekCount = jdbc.queryForObject(
                "SELECT COUNT(*) FROM user_encryption_key WHERE user_id = ?", Long.class, userId);
        assertEquals(0L, dekCount, "DEK must be removed for cryptographic erasure");
    }

    @Test
    void deleteAccount_idempotent_secondCallDoesNotThrow() throws Exception {
        String[] tokens = registerAndGetTokens("erase-twice@mova.app");
        String accessToken = tokens[0];

        // First deletion succeeds.
        mvc.perform(delete("/api/v1/account")
                        .header("Authorization", "Bearer " + accessToken))
                .andExpect(status().isOk());

        // Second deletion: the access token may still be valid (short-lived JWT),
        // but the underlying softDeleteUser should handle the already-deleted case
        // gracefully. We accept either a 200 (idempotent) or a 4xx (token/session
        // revoked) — neither should be a 500.
        int status = mvc.perform(delete("/api/v1/account")
                        .header("Authorization", "Bearer " + accessToken))
                .andReturn().getResponse().getStatus();
        assertTrue(status < 500, "second deletion must not cause a server error, got: " + status);
    }
}
