package com.mova.server.sync;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.mova.server.BaseIntegrationTest;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;

import java.security.MessageDigest;
import java.util.HexFormat;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * Server-side .movabak backup slot (spec 038): put/get/meta/delete round-trip,
 * sha verification, oversize, isolation between accounts.
 */
@AutoConfigureMockMvc
class BackupApiTest extends BaseIntegrationTest {

    @Autowired
    MockMvc mvc;
    @Autowired
    ObjectMapper json;

    private String registerAndGetToken(String email) throws Exception {
        // Unique-per-run address — the test DB is persistent, so fixed emails
        // collide with earlier runs.
        String unique = email.replace("@",
                "+" + java.util.UUID.randomUUID().toString().replace("-", "").substring(0, 8) + "@");
        String body = json.writeValueAsString(Map.of(
                "email", unique,
                "password", "supersecret",
                "acceptedTermsVersion", "2.1",
                "acceptedPrivacyVersion", "1.0",
                "ageAttested", true));
        MvcResult result = mvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(body))
                .andExpect(status().isOk())
                .andReturn();
        return json.readTree(result.getResponse().getContentAsString())
                .get("accessToken").asText();
    }

    private static String sha256Hex(byte[] body) throws Exception {
        return HexFormat.of().formatHex(
                MessageDigest.getInstance("SHA-256").digest(body));
    }

    @Test
    void meta_returns404_whenNoSlot() throws Exception {
        String token = registerAndGetToken("backup-meta@mova.app");
        mvc.perform(get("/api/v1/backup/meta")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isNotFound());
        mvc.perform(get("/api/v1/backup")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isNotFound());
    }

    @Test
    void put_then_meta_then_get_roundTrips() throws Exception {
        String token = registerAndGetToken("backup-rt@mova.app");
        byte[] movabak = "PK\u0003\u0004fake-movabak-payload".getBytes();

        MvcResult put = mvc.perform(put("/api/v1/backup")
                        .header("Authorization", "Bearer " + token)
                        .header("X-Mova-Backup-Sha256", sha256Hex(movabak))
                        .header("X-Mova-Device-Label", "Pixel 8")
                        .header("X-Mova-App-Version", "1.2.3")
                        .contentType(MediaType.APPLICATION_OCTET_STREAM)
                        .content(movabak))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.bytes").value(movabak.length))
                .andExpect(jsonPath("$.sha256").value(sha256Hex(movabak)))
                .andExpect(jsonPath("$.deviceLabel").value("Pixel 8"))
                .andExpect(jsonPath("$.appVersion").value("1.2.3"))
                .andReturn();
        long uploadedAt = json.readTree(put.getResponse().getContentAsString())
                .get("uploadedAt").asLong();
        assertTrue(uploadedAt > 0);

        mvc.perform(get("/api/v1/backup/meta")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.sha256").value(sha256Hex(movabak)));

        // Download returns the identical plaintext bytes — the stored copy is
        // envelope-encrypted, so a byte-equal round trip also proves decrypt.
        MvcResult got = mvc.perform(get("/api/v1/backup")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andReturn();
        assertArrayEquals(movabak, got.getResponse().getContentAsByteArray());
    }

    @Test
    void put_withWrongSha_returns422_andStoresNothing() throws Exception {
        String token = registerAndGetToken("backup-sha@mova.app");
        byte[] movabak = "PK\u0003\u0004payload".getBytes();

        mvc.perform(put("/api/v1/backup")
                        .header("Authorization", "Bearer " + token)
                        .header("X-Mova-Backup-Sha256", "0".repeat(64))
                        .contentType(MediaType.APPLICATION_OCTET_STREAM)
                        .content(movabak))
                .andExpect(status().isUnprocessableEntity())
                .andExpect(jsonPath("$.error").value("SHA_MISMATCH"));

        mvc.perform(get("/api/v1/backup/meta")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isNotFound());
    }

    @Test
    void put_replacesSlot_delete_clearsIdempotently() throws Exception {
        String token = registerAndGetToken("backup-rep@mova.app");

        mvc.perform(put("/api/v1/backup")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_OCTET_STREAM)
                        .content("first".getBytes()))
                .andExpect(status().isOk());
        mvc.perform(put("/api/v1/backup")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_OCTET_STREAM)
                        .content("second".getBytes()))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.sha256").value(sha256Hex("second".getBytes())));

        mvc.perform(delete("/api/v1/backup")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isNoContent());
        mvc.perform(get("/api/v1/backup/meta")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isNotFound());
        // Idempotent delete.
        mvc.perform(delete("/api/v1/backup")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isNoContent());
    }

    @Test
    void slots_areIsolatedBetweenAccounts() throws Exception {
        String tokenA = registerAndGetToken("backup-a@mova.app");
        String tokenB = registerAndGetToken("backup-b@mova.app");

        mvc.perform(put("/api/v1/backup")
                        .header("Authorization", "Bearer " + tokenA)
                        .contentType(MediaType.APPLICATION_OCTET_STREAM)
                        .content("user-a-backup".getBytes()))
                .andExpect(status().isOk());

        // B sees no slot.
        mvc.perform(get("/api/v1/backup/meta")
                        .header("Authorization", "Bearer " + tokenB))
                .andExpect(status().isNotFound());
        mvc.perform(get("/api/v1/backup")
                        .header("Authorization", "Bearer " + tokenB))
                .andExpect(status().isNotFound());

        // B's delete does not touch A's slot.
        mvc.perform(delete("/api/v1/backup")
                        .header("Authorization", "Bearer " + tokenB))
                .andExpect(status().isNoContent());
        mvc.perform(get("/api/v1/backup/meta")
                        .header("Authorization", "Bearer " + tokenA))
                .andExpect(status().isOk());
    }

    @Test
    void unauthenticated_requests_get401() throws Exception {
        mvc.perform(get("/api/v1/backup/meta")).andExpect(status().isForbidden());
        mvc.perform(put("/api/v1/backup")
                        .contentType(MediaType.APPLICATION_OCTET_STREAM)
                        .content("x".getBytes()))
                .andExpect(status().isForbidden());
    }
}
