package com.mova.server.security;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.mova.server.BaseIntegrationTest;
import com.mova.server.security.crypto.EnvelopeEncryptionService;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;

import java.util.Base64;
import java.util.List;
import java.util.Map;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * Proves the envelope-encryption layer actually encrypts biometric payloads at rest:
 * the stored BYTEA column is ciphertext (not the plaintext the client sent), and the
 * pull returns the original plaintext back to the authenticated client (transparent
 * at-rest encryption).
 */
@AutoConfigureMockMvc
class EnvelopeEncryptionTest extends BaseIntegrationTest {

    @Autowired MockMvc mvc;
    @Autowired ObjectMapper json;
    @Autowired JdbcTemplate jdbc;
    @Autowired EnvelopeEncryptionService envelope;

    /** Unique-per-run address — the test DB is persistent, so fixed emails collide
     *  with earlier runs ("Email already registered" → 400). */
    private static String uniqueEmail(String base) {
        return base.replace("@",
                "+" + UUID.randomUUID().toString().replace("-", "").substring(0, 8) + "@");
    }

    private String registerAndGetToken(String email) throws Exception {
        String body = json.writeValueAsString(Map.of("email", email, "password", "supersecret",
                "acceptedTermsVersion", "2.1",
                "acceptedPrivacyVersion", "1.0",
                "ageAttested", true));
        MvcResult result = mvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isOk()).andReturn();
        return json.readTree(result.getResponse().getContentAsString()).get("accessToken").asText();
    }

    @Test
    void blobPayload_isEncryptedAtRest_andRoundTrips() throws Exception {
        String email = uniqueEmail("enc@mova.app");
        String token = registerAndGetToken(email);
        UUID userId = jdbc.queryForObject(
                "SELECT id FROM user_account WHERE email = ?", UUID.class, email);

        byte[] plaintext = new byte[]{0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08};
        String base64 = Base64.getEncoder().encodeToString(plaintext);

        String uploadBody = json.writeValueAsString(Map.of(
                "table", "raw_imu_sample",
                "rows", List.of(Map.of(
                        "device_id", "my-whoop", "ts", 1700000000, "samples", base64))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON).content(uploadBody))
                .andExpect(status().isOk());

        // The stored column must NOT equal the plaintext bytes — it is ciphertext.
        byte[] stored = jdbc.queryForObject(
                "SELECT samples FROM raw_imu_sample WHERE user_id = ? AND ts = 1700000000",
                byte[].class, userId);
        assertNotNull(stored);
        assertNotEquals(plaintext.length, stored.length,
                "stored payload must be ciphertext (IV + GCM tag added), not the plaintext");
        assertFalse(java.util.Arrays.equals(plaintext, stored),
                "stored payload must not be the plaintext");

        // The user must have a per-tenant DEK.
        Long keyCount = jdbc.queryForObject(
                "SELECT COUNT(*) FROM user_encryption_key WHERE user_id = ?", Long.class, userId);
        assertEquals(1L, keyCount, "user must have an envelope-encryption DEK");

        // Pull returns the original plaintext back to the authenticated client.
        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "raw_imu_sample").param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows[0].samples").value(base64));
    }

    @Test
    void envelopeEncryption_roundTripsArbitraryBytes() {
        UUID userId = UUID.randomUUID();
        // Ensure a user_account row exists for the FK.
        jdbc.update("INSERT INTO user_account (id, email) VALUES (?, ?) ON CONFLICT DO NOTHING",
                userId, uniqueEmail("envelope-rt@mova.app"));
        byte[] payload = "biometric-payload-HRV-12345".getBytes();
        byte[] ct = envelope.encrypt(userId, payload);
        assertNotEquals(payload.length, ct.length);
        byte[] back = envelope.decrypt(userId, ct);
        assertArrayEquals(payload, back);
    }
}
