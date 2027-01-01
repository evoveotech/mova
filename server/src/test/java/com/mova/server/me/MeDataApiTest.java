package com.mova.server.me;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.mova.server.BaseIntegrationTest;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;

import java.util.Base64;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * User-facing read-only dashboard (spec 040): every /api/v1/me/** endpoint
 * requires a user JWT and is scoped to the caller — the path carries no
 * user id, so cross-user reads are impossible by construction (AC-01/02).
 * The summary carries the E2E flag so the page can label the truncated
 * view honestly (AC-04).
 */
@AutoConfigureMockMvc
class MeDataApiTest extends BaseIntegrationTest {

    @Autowired
    MockMvc mvc;
    @Autowired
    ObjectMapper json;
    @Autowired
    JdbcTemplate jdbc;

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

    private String userIdOf(String token) throws Exception {
        MvcResult me = mvc.perform(get("/api/v1/auth/me")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andReturn();
        return json.readTree(me.getResponse().getContentAsString())
                .get("id").asText();
    }

    private void seedDailyMetric(String userId, String day, double recovery) {
        jdbc.update("""
                INSERT INTO daily_metric
                    (user_id, device_id, day, recovery, strain, avg_hrv, resting_hr,
                     total_sleep_min, steps)
                VALUES (?::uuid, 'test-device', ?, ?, 12.5, 55.0, 60.0, 420, 8000)
                ON CONFLICT DO NOTHING
                """, userId, day, recovery);
    }

    @Test
    void unauthenticated_gets401() throws Exception {
        mvc.perform(get("/api/v1/me/summary"))
                .andExpect(status().isUnauthorized());
        mvc.perform(get("/api/v1/me/charts/daily-metrics"))
                .andExpect(status().isUnauthorized());
        mvc.perform(get("/api/v1/me/charts/hr"))
                .andExpect(status().isUnauthorized());
        mvc.perform(get("/api/v1/me/charts/workouts"))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void summary_returnsAccountShapeAndTableCounts() throws Exception {
        String token = registerAndGetToken("me-sum@mova.app");
        MvcResult res = mvc.perform(get("/api/v1/me/summary")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andReturn();
        var node = json.readTree(res.getResponse().getContentAsString());
        assertTrue(node.get("email").asText().contains("me-sum+"));
        assertFalse(node.get("e2e").asBoolean(), "fresh account is at-rest tier");
        assertTrue(node.get("tables").isArray());
        assertTrue(node.get("tables").size() > 0);
    }

    @Test
    void dailyMetrics_servesCallersRowsOnly() throws Exception {
        String tokenA = registerAndGetToken("me-a@mova.app");
        String tokenB = registerAndGetToken("me-b@mova.app");
        String userA = userIdOf(tokenA);
        String userB = userIdOf(tokenB);
        seedDailyMetric(userA, "2027-01-01", 77.0);
        seedDailyMetric(userB, "2027-01-01", 33.0);
        seedDailyMetric(userB, "2027-01-02", 90.0);

        MvcResult a = mvc.perform(get("/api/v1/me/charts/daily-metrics")
                        .param("days", "365")
                        .header("Authorization", "Bearer " + tokenA))
                .andExpect(status().isOk())
                .andReturn();
        var rowsA = json.readTree(a.getResponse().getContentAsString());
        assertEquals(1, rowsA.size());
        assertEquals(77.0, rowsA.get(0).get("recovery").asDouble(), 0.01);

        // B sees its own two rows — never A's.
        MvcResult b = mvc.perform(get("/api/v1/me/charts/daily-metrics")
                        .param("days", "365")
                        .header("Authorization", "Bearer " + tokenB))
                .andExpect(status().isOk())
                .andReturn();
        var rowsB = json.readTree(b.getResponse().getContentAsString());
        assertEquals(2, rowsB.size());
        for (var row : rowsB) {
            assertNotEquals(77.0, row.get("recovery").asDouble(), 0.01);
        }
    }

    @Test
    void summary_flagsE2eAccount() throws Exception {
        String token = registerAndGetToken("me-e2e@mova.app");
        mvc.perform(get("/api/v1/me/summary")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.e2e").value(false));

        mvc.perform(put("/api/v1/e2e/bundle")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of(
                                "salt", B64.encodeToString(new byte[16]),
                                "wrappedDek", B64.encodeToString(new byte[60]),
                                "iterations", 210000,
                                "keyVersion", 1))))
                .andExpect(status().isNoContent());

        mvc.perform(get("/api/v1/me/summary")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.e2e").value(true));
    }

    @Test
    void chartEndpoints_respondForAuthenticatedUser() throws Exception {
        String token = registerAndGetToken("me-charts@mova.app");
        seedDailyMetric(userIdOf(token), "2027-01-01", 55.0);
        mvc.perform(get("/api/v1/me/charts/recovery-heatmap")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk());
        mvc.perform(get("/api/v1/me/charts/sleep-sessions")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk());
        mvc.perform(get("/api/v1/me/charts/workouts")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk());
        mvc.perform(get("/api/v1/me/charts/hr-dates")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk());
    }
}
