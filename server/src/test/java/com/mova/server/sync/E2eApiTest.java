package com.mova.server.sync;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.mova.server.BaseIntegrationTest;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;

import java.util.Base64;
import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * E2E ciphertext channel (spec 010): bundle lifecycle, ciphertext upload/pull
 * round-trip with cursor semantics identical to the plaintext mirrors, status,
 * and RLS isolation between accounts. The payloads here are opaque bytes —
 * the server must store and serve them verbatim without inspecting.
 */
@AutoConfigureMockMvc
class E2eApiTest extends BaseIntegrationTest {

    @Autowired
    MockMvc mvc;
    @Autowired
    ObjectMapper json;

    private static final Base64.Encoder B64 = Base64.getEncoder();

    private String registerAndGetToken(String email) throws Exception {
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

    private void putBundle(String token) throws Exception {
        putBundle(token, new byte[16], new byte[60]);
    }

    private void putBundle(String token, byte[] salt, byte[] wrappedDek) throws Exception {
        mvc.perform(put("/api/v1/e2e/bundle")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of(
                                "salt", B64.encodeToString(salt),
                                "wrappedDek", B64.encodeToString(wrappedDek),
                                "iterations", 210000,
                                "keyVersion", 1))))
                .andExpect(status().isNoContent());
    }

    @Test
    void bundle_returns404_onAtRestTier() throws Exception {
        String token = registerAndGetToken("e2e-none@mova.app");
        mvc.perform(get("/api/v1/e2e/bundle")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isNotFound());
    }

    @Test
    void bundle_putThenGet_roundTripsOpaqueFields() throws Exception {
        String token = registerAndGetToken("e2e-bundle@mova.app");
        byte[] salt = new byte[16];
        byte[] wrapped = new byte[60];
        for (int i = 0; i < 60; i++) wrapped[i] = (byte) i;
        putBundle(token, salt, wrapped);
        MvcResult get = mvc.perform(get("/api/v1/e2e/bundle")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andReturn();
        var node = json.readTree(get.getResponse().getContentAsString());
        assertEquals(B64.encodeToString(salt), node.get("salt").asText());
        assertEquals(B64.encodeToString(wrapped), node.get("wrappedDek").asText());
        assertEquals(210000, node.get("iterations").asInt());
        assertEquals(1, node.get("keyVersion").asInt());
    }

    @Test
    void bundle_put_rejectsBadSaltLength() throws Exception {
        String token = registerAndGetToken("e2e-badsalt@mova.app");
        mvc.perform(put("/api/v1/e2e/bundle")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of(
                                "salt", B64.encodeToString(new byte[8]),
                                "wrappedDek", B64.encodeToString(new byte[60]),
                                "iterations", 210000,
                                "keyVersion", 1))))
                .andExpect(status().isBadRequest());
    }

    @Test
    void upload_then_pull_roundTripsCiphertextVerbatim() throws Exception {
        String token = registerAndGetToken("e2e-rows@mova.app");
        putBundle(token);
        byte[] ct1 = "nonce+ciphertext+tag-row-one-payload".getBytes();
        byte[] ct2 = "nonce+ciphertext+tag-row-two-payload".getBytes();
        byte[] key1 = new byte[16];
        byte[] key2 = new byte[16];
        key2[0] = 1;
        String body = json.writeValueAsString(Map.of(
                "table", "daily_metric",
                "rows", List.of(
                        Map.of("k", B64.encodeToString(key1), "d", B64.encodeToString(ct1)),
                        Map.of("k", B64.encodeToString(key2), "d", B64.encodeToString(ct2)))));

        mvc.perform(post("/api/v1/e2e/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(body))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(2));

        MvcResult pull = mvc.perform(get("/api/v1/e2e/pull")
                        .param("table", "daily_metric")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andReturn();
        var rows = json.readTree(pull.getResponse().getContentAsString()).get("rows");
        assertEquals(2, rows.size());
        var payloads = rows.findValuesAsText("d");
        assertTrue(payloads.contains(B64.encodeToString(ct1)));
        assertTrue(payloads.contains(B64.encodeToString(ct2)));

        // Second pull at the returned cursor is empty — cursor semantics.
        long upTo = json.readTree(pull.getResponse().getContentAsString()).get("upTo").asLong();
        assertTrue(upTo > 0);
        mvc.perform(get("/api/v1/e2e/pull")
                        .param("table", "daily_metric")
                        .param("since", String.valueOf(upTo))
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows.length()").value(0))
                .andExpect(jsonPath("$.hasMore").value(false));
    }

    @Test
    void upload_sameBlindKey_upserts() throws Exception {
        String token = registerAndGetToken("e2e-upsert@mova.app");
        putBundle(token);
        byte[] key = new byte[16];
        String row = json.writeValueAsString(Map.of(
                "table", "hr_sample",
                "rows", List.of(Map.of("k", B64.encodeToString(key), "d", B64.encodeToString("v1".getBytes())))));
        mvc.perform(post("/api/v1/e2e/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON).content(row))
                .andExpect(status().isOk());
        String row2 = json.writeValueAsString(Map.of(
                "table", "hr_sample",
                "rows", List.of(Map.of("k", B64.encodeToString(key), "d", B64.encodeToString("v2".getBytes())))));
        mvc.perform(post("/api/v1/e2e/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON).content(row2))
                .andExpect(status().isOk());

        MvcResult pull = mvc.perform(get("/api/v1/e2e/pull")
                        .param("table", "hr_sample").param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk()).andReturn();
        var rows = json.readTree(pull.getResponse().getContentAsString()).get("rows");
        assertEquals(1, rows.size());
        assertEquals(B64.encodeToString("v2".getBytes()), rows.get(0).get("d").asText());
    }

    @Test
    void upload_rejectsUnknownTable() throws Exception {
        String token = registerAndGetToken("e2e-badtable@mova.app");
        putBundle(token);
        mvc.perform(post("/api/v1/e2e/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of(
                                "table", "not_a_table",
                                "rows", List.of(Map.of("k", B64.encodeToString(new byte[16]),
                                        "d", B64.encodeToString(new byte[28])))))))
                .andExpect(status().isBadRequest());
    }

    @Test
    void status_reportsPerTableCounts() throws Exception {
        String token = registerAndGetToken("e2e-status@mova.app");
        putBundle(token);
        mvc.perform(post("/api/v1/e2e/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of(
                                "table", "journal",
                                "rows", List.of(
                                        Map.of("k", B64.encodeToString(new byte[]{1}),
                                                "d", B64.encodeToString(new byte[28])),
                                        Map.of("k", B64.encodeToString(new byte[]{2}),
                                                "d", B64.encodeToString(new byte[28])))))))
                .andExpect(status().isOk());
        MvcResult status = mvc.perform(get("/api/v1/e2e/status")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk()).andReturn();
        var tables = json.readTree(status.getResponse().getContentAsString()).get("tables");
        assertEquals(1, tables.size());
        assertEquals("journal", tables.get(0).get("table").asText());
        assertEquals(2, tables.get(0).get("count").asInt());
        assertTrue(tables.get(0).get("lastUpdatedAt").asLong() > 0);
    }

    @Test
    void rls_isolatesAccounts() throws Exception {
        String a = registerAndGetToken("e2e-a@mova.app");
        String b = registerAndGetToken("e2e-b@mova.app");
        putBundle(a);
        putBundle(b);
        mvc.perform(post("/api/v1/e2e/upload")
                        .header("Authorization", "Bearer " + a)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of(
                                "table", "journal",
                                "rows", List.of(Map.of("k", B64.encodeToString(new byte[]{9}),
                                        "d", B64.encodeToString(new byte[28])))))))
                .andExpect(status().isOk());

        // B sees no rows and an empty status.
        mvc.perform(get("/api/v1/e2e/pull")
                        .param("table", "journal").param("since", "0")
                        .header("Authorization", "Bearer " + b))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows.length()").value(0));
        mvc.perform(get("/api/v1/e2e/status")
                        .header("Authorization", "Bearer " + b))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.tables.length()").value(0));
    }

    @Test
    void disable_wipesBundleAndRows() throws Exception {
        String token = registerAndGetToken("e2e-off@mova.app");
        putBundle(token);
        mvc.perform(post("/api/v1/e2e/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of(
                                "table", "journal",
                                "rows", List.of(Map.of("k", B64.encodeToString(new byte[]{7}),
                                        "d", B64.encodeToString(new byte[28])))))))
                .andExpect(status().isOk());
        mvc.perform(delete("/api/v1/e2e/bundle")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isNoContent());
        mvc.perform(get("/api/v1/e2e/bundle")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isNotFound());
        mvc.perform(get("/api/v1/e2e/pull")
                        .param("table", "journal").param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows.length()").value(0));
    }
}
