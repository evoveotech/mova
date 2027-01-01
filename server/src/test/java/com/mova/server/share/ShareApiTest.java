package com.mova.server.share;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.mova.server.BaseIntegrationTest;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;

import java.util.Map;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * Coach/partner read-sharing (spec 039): create/list/revoke lifecycle, the
 * public token-gated read, 404-vs-410 semantics, and cross-account isolation
 * (a link serves the owner's rows only — app-level user_id filter plus the
 * owner's tenant context).
 */
@AutoConfigureMockMvc
class ShareApiTest extends BaseIntegrationTest {

    @Autowired
    MockMvc mvc;
    @Autowired
    ObjectMapper json;
    @Autowired
    JdbcTemplate jdbc;

    private String registerAndGetToken(String email) throws Exception {
        String unique = email.replace("@",
                "+" + UUID.randomUUID().toString().replace("-", "").substring(0, 8) + "@");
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

    private JsonNode createShare(String token, String label) throws Exception {
        MvcResult res = mvc.perform(post("/api/v1/shares")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of("label", label))))
                .andExpect(status().isOk())
                .andReturn();
        return json.readTree(res.getResponse().getContentAsString());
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
    void create_returnsTokenOnce_listShowsMetadataOnly() throws Exception {
        String token = registerAndGetToken("share-a@mova.app");
        JsonNode created = createShare(token, "Coach Sam");

        String shareToken = created.get("token").asText();
        assertTrue(shareToken.length() > 30);
        assertTrue(created.get("url").asText().contains("/shared.html#t=" + shareToken));

        MvcResult list = mvc.perform(get("/api/v1/shares")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andReturn();
        String body = list.getResponse().getContentAsString();
        assertTrue(body.contains("Coach Sam"));
        assertFalse(body.contains(shareToken), "list must never echo the token");
    }

    @Test
    void publicView_servesOwnerRowsOnly() throws Exception {
        String tokenA = registerAndGetToken("share-own-a@mova.app");
        String tokenB = registerAndGetToken("share-own-b@mova.app");
        String userA = userIdOf(tokenA);
        String userB = userIdOf(tokenB);
        seedDailyMetric(userA, "2027-01-01", 77.0);
        seedDailyMetric(userB, "2027-01-01", 33.0);

        JsonNode created = createShare(tokenA, "A's coach");
        String shareToken = created.get("token").asText();

        MvcResult view = mvc.perform(get("/api/v1/shared/" + shareToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.label").value("A's coach"))
                .andReturn();
        String body = view.getResponse().getContentAsString();
        assertTrue(body.contains("77"), "owner's metric should be present");
        assertFalse(body.contains("\"recovery\":33"), "other user's rows must never leak");
    }

    @Test
    void revokedLink_serves410_unknownLink_serves404() throws Exception {
        String token = registerAndGetToken("share-rev@mova.app");
        JsonNode created = createShare(token, "temp");
        String id = created.get("id").asText();
        String shareToken = created.get("token").asText();

        mvc.perform(delete("/api/v1/shares/" + id)
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isNoContent());

        mvc.perform(get("/api/v1/shared/" + shareToken))
                .andExpect(status().isGone());
        mvc.perform(get("/api/v1/shared/" + shareToken + "/meta"))
                .andExpect(status().isGone());

        mvc.perform(get("/api/v1/shared/no-such-token-at-all"))
                .andExpect(status().isNotFound());
    }

    @Test
    void revoke_otherUsersLink_is404_noOracle() throws Exception {
        String tokenA = registerAndGetToken("share-x-a@mova.app");
        String tokenB = registerAndGetToken("share-x-b@mova.app");
        JsonNode created = createShare(tokenA, "A only");

        mvc.perform(delete("/api/v1/shares/" + created.get("id").asText())
                        .header("Authorization", "Bearer " + tokenB))
                .andExpect(status().isNotFound());

        // A's link is still live — B's delete did not touch it.
        mvc.perform(get("/api/v1/shared/" + created.get("token").asText() + "/meta"))
                .andExpect(status().isOk());
    }

    @Test
    void expiredLink_serves410() throws Exception {
        String token = registerAndGetToken("share-exp@mova.app");
        JsonNode created = createShare(token, "expiring");
        // Force the expiry into the past — exercising the same check a real
        // expiry takes.
        jdbc.update("UPDATE share_link SET expires_at = now() - interval '1 day' WHERE id = ?::uuid",
                created.get("id").asText());
        mvc.perform(get("/api/v1/shared/" + created.get("token").asText()))
                .andExpect(status().isGone());
    }

    @Test
    void sharesEndpoints_requireAuth() throws Exception {
        mvc.perform(get("/api/v1/shares")).andExpect(status().isForbidden());
        mvc.perform(post("/api/v1/shares")
                        .contentType(MediaType.APPLICATION_JSON).content("{}"))
                .andExpect(status().isForbidden());
    }
}
