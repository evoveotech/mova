package com.mova.server.profile;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.mova.server.BaseIntegrationTest;
import com.mova.server.admin.service.AdminJwtService;
import com.mova.server.security.crypto.EnvelopeEncryptionService;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;

import java.sql.Connection;
import java.sql.DriverManager;
import java.util.List;
import java.util.Map;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * Integration tests for {@code GET/PUT /api/v1/profile} (unified-profile spec
 * §3.2/§3.3): 404 before first store, encrypted-at-rest storage, per-field
 * LWW merge over the wire, validation → 400, RLS tenant isolation on the new
 * table, and decrypted inclusion in the GDPR Art-20 admin export.
 */
@AutoConfigureMockMvc
class ProfileApiTest extends BaseIntegrationTest {

    @Autowired MockMvc mvc;
    @Autowired ObjectMapper json;
    @Autowired JdbcTemplate jdbc;
    @Autowired EnvelopeEncryptionService envelope;
    @Autowired AdminJwtService adminJwt;

    // Env-overridable like BaseIntegrationTest (see RowLevelSecurityTest).
    private static final String JDBC_URL = System.getenv().getOrDefault(
            "TEST_DB_URL", "jdbc:postgresql://localhost:5432/mova");
    private static final String JDBC_USER =
            System.getenv().getOrDefault("TEST_DB_USERNAME", "mova");
    private static final String JDBC_PASSWORD =
            System.getenv().getOrDefault("TEST_DB_PASSWORD", "mova");

    /** Unique-per-run address — the test DB is persistent, so fixed emails collide. */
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

    private UUID userIdFor(String email) {
        return jdbc.queryForObject(
                "SELECT id FROM user_account WHERE email = ?", UUID.class, email);
    }

    private MvcResult putProfile(String token, Map<String, Object> doc) throws Exception {
        return mvc.perform(put("/api/v1/profile")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(doc)))
                .andReturn();
    }

    // == GET ==

    @Test
    void get_neverStored_returns404() throws Exception {
        String token = registerAndGetToken(uniqueEmail("prof-404@mova.app"));
        mvc.perform(get("/api/v1/profile")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isNotFound());
    }

    @Test
    void get_unauthenticated_isRejected() throws Exception {
        mvc.perform(get("/api/v1/profile"))
                .andExpect(status().isForbidden());
        mvc.perform(put("/api/v1/profile")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"fields\":{}}"))
                .andExpect(status().isForbidden());
    }

    // == PUT + GET round trip ==

    @Test
    void put_thenGet_roundTripsDocument() throws Exception {
        String token = registerAndGetToken(uniqueEmail("prof-rt@mova.app"));
        Map<String, Object> doc = Map.of(
                "fields", Map.of(
                        "dateOfBirth", "1990-05-12",
                        "sex", "male",
                        "weightKg", 66 / 2.20462262185,
                        "heightCm", 91 * 2.54,
                        "waistCm", 84.0,
                        "hrMaxOverride", 230,
                        "hrZoneThresholds", List.of(140, 150, 160, 170, 250),
                        "stepsManualCoefficient", 50),
                "fieldTimestamps", Map.of("weightKg", 200L),
                "updatedAt", 200L);

        putProfile(token, doc);
        mvc.perform(get("/api/v1/profile")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.fields.dateOfBirth").value("1990-05-12"))
                .andExpect(jsonPath("$.fields.sex").value("male"))
                .andExpect(jsonPath("$.fields.weightKg").value(66 / 2.20462262185))
                .andExpect(jsonPath("$.fields.heightCm").value(91 * 2.54))
                .andExpect(jsonPath("$.fields.hrMaxOverride").value(230))
                .andExpect(jsonPath("$.fields.stepsManualCoefficient").value(50))
                .andExpect(jsonPath("$.fields.hrZoneThresholds[4]").value(250))
                .andExpect(jsonPath("$.fields.hrZoneThresholds.length()").value(5))
                .andExpect(jsonPath("$.fieldTimestamps.weightKg").value(200))
                .andExpect(jsonPath("$.updatedAt").value(200));
    }

    @Test
    void dayCycleSurvivesLegacyClientsAndRejectsUnknownModes() throws Exception {
        String token = registerAndGetToken(uniqueEmail("day-cycle@mova.app"));
        assertEquals(200, putProfile(token, Map.of("fields", Map.of("dayCycleMode", "midnight"),
                "fieldTimestamps", Map.of("dayCycleMode", 100))).getResponse().getStatus());
        assertEquals(200, putProfile(token, Map.of("fields", Map.of("weightKg", 72))).getResponse().getStatus());
        assertEquals(400, putProfile(token, Map.of("fields", Map.of("dayCycleMode", "unknown")))
                .getResponse().getStatus());
        mvc.perform(get("/api/v1/profile").header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.fields.dayCycleMode").value("midnight"))
                .andExpect(jsonPath("$.fieldTimestamps.dayCycleMode").value(100));
    }

    @Test
    void put_withoutTimestamps_stillStoresFields() throws Exception {
        // First-device bootstrap: fields with no fieldTimestamps must persist
        // (absent local value → remote fills it).
        String token = registerAndGetToken(uniqueEmail("prof-boot@mova.app"));
        putProfile(token, Map.of("fields", Map.of("weightKg", 75.5, "sex", "female")));
        mvc.perform(get("/api/v1/profile")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.fields.weightKg").value(75.5))
                .andExpect(jsonPath("$.fields.sex").value("female"))
                .andExpect(jsonPath("$.updatedAt").value(0));
    }

    @Test
    void put_mergesPerField_remoteNewerWins_staleRemoteLoses() throws Exception {
        String token = registerAndGetToken(uniqueEmail("prof-merge@mova.app"));

        // First PUT: weightKg@200, sex@100.
        MvcResult r1 = putProfile(token, Map.of(
                "fields", Map.of("weightKg", 75.5, "sex", "male"),
                "fieldTimestamps", Map.of("weightKg", 200L, "sex", 100L)));
        assertEquals(200, r1.getResponse().getStatus());

        // Second PUT: weightKg@100 (STALE — must lose) + heightCm@300 (new field).
        mvc.perform(put("/api/v1/profile")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of(
                                "fields", Map.of("weightKg", 70.0, "heightCm", 180.0),
                                "fieldTimestamps", Map.of("weightKg", 100L, "heightCm", 300L)))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.fields.weightKg").value(75.5))   // stored doc keeps newer field
                .andExpect(jsonPath("$.fields.heightCm").value(180.0))  // new field merges in
                .andExpect(jsonPath("$.fields.sex").value("male"))      // absent remote field keeps
                .andExpect(jsonPath("$.fieldTimestamps.weightKg").value(200))
                .andExpect(jsonPath("$.fieldTimestamps.heightCm").value(300))
                .andExpect(jsonPath("$.updatedAt").value(300));

        // The stored document converged to the same merged result.
        mvc.perform(get("/api/v1/profile")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.fields.weightKg").value(75.5))
                .andExpect(jsonPath("$.fields.heightCm").value(180.0))
                .andExpect(jsonPath("$.fields.sex").value("male"));
    }

    @Test
    void put_newerRemote_overwritesStoredField() throws Exception {
        String token = registerAndGetToken(uniqueEmail("prof-lww@mova.app"));
        putProfile(token, Map.of(
                "fields", Map.of("weightKg", 70.0),
                "fieldTimestamps", Map.of("weightKg", 100L)));
        mvc.perform(put("/api/v1/profile")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of(
                                "fields", Map.of("weightKg", 75.0),
                                "fieldTimestamps", Map.of("weightKg", 200L)))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.fields.weightKg").value(75.0))
                .andExpect(jsonPath("$.fieldTimestamps.weightKg").value(200));
    }

    // == At-rest encryption ==

    @Test
    void put_isEncryptedAtRest_andDecryptsBackToDocument() throws Exception {
        String email = uniqueEmail("prof-enc@mova.app");
        String token = registerAndGetToken(email);
        UUID userId = userIdFor(email);

        putProfile(token, Map.of(
                "fields", Map.of("weightKg", 75.5, "dateOfBirth", "1990-05-12"),
                "fieldTimestamps", Map.of("weightKg", 200L, "dateOfBirth", 150L)));

        byte[] stored = jdbc.queryForObject(
                "SELECT payload_encrypted FROM user_profile WHERE user_id = ?",
                byte[].class, userId);
        assertNotNull(stored, "user_profile row must exist");
        String storedStr = new String(stored, java.nio.charset.StandardCharsets.UTF_8);
        assertFalse(storedStr.contains("weightKg"),
                "payload_encrypted must be ciphertext, not the plaintext document");
        assertFalse(storedStr.contains("1990-05-12"));

        // Decrypt with the user's DEK → the same document comes back.
        byte[] plain = envelope.decrypt(userId, stored);
        var doc = json.readValue(plain, com.mova.server.profile.dto.ProfileDocument.class);
        assertEquals(75.5, doc.fields().get("weightKg"));
        assertEquals("1990-05-12", doc.fields().get("dateOfBirth"));
        assertEquals(200L, doc.fieldTimestamps().get("weightKg"));
    }

    // == Validation → 400 ==

    @Test
    void put_unknownField_returns400() throws Exception {
        String token = registerAndGetToken(uniqueEmail("prof-v1@mova.app"));
        mvc.perform(put("/api/v1/profile")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of(
                                "fields", Map.of("nickname", "hacker")))))
                .andExpect(status().isBadRequest());
    }

    @Test
    void put_unknownTopLevelKey_returns400() throws Exception {
        String token = registerAndGetToken(uniqueEmail("prof-v2@mova.app"));
        mvc.perform(put("/api/v1/profile")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"fields\":{},\"avatar\":\"data:image/png;base64,xx\"}"))
                .andExpect(status().isBadRequest());
    }

    @Test
    void put_invalidSex_returns400() throws Exception {
        String token = registerAndGetToken(uniqueEmail("prof-v3@mova.app"));
        mvc.perform(put("/api/v1/profile")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of(
                                "fields", Map.of("sex", "other")))))
                .andExpect(status().isBadRequest());
    }

    @Test
    void put_outOfRangeNumerics_return400() throws Exception {
        String token = registerAndGetToken(uniqueEmail("prof-v4@mova.app"));
        for (Map<String, Object> fields : List.of(
                Map.<String, Object>of("weightKg", 12.0),      // below 30
                Map.<String, Object>of("weightKg", 400.0),     // above 250
                Map.<String, Object>of("heightCm", 90.0),      // below 120
                Map.<String, Object>of("hrMaxOverride", 300),  // above 220
                Map.<String, Object>of("waistCm", -1.0),       // negative
                Map.<String, Object>of("stepsManualCoefficient", -0.5))) {
            mvc.perform(put("/api/v1/profile")
                            .header("Authorization", "Bearer " + token)
                            .contentType(MediaType.APPLICATION_JSON)
                            .content(json.writeValueAsString(Map.of("fields", fields))))
                    .andExpect(status().isBadRequest());
        }
    }

    @Test
    void put_badZoneThresholds_return400() throws Exception {
        String token = registerAndGetToken(uniqueEmail("prof-v5@mova.app"));
        for (List<?> zones : List.of(
                List.of(180, 170, 160),              // wrong length (not 0 or 5)
                List.of(180, 170, 160, 150, 10),     // entry below 30
                List.of(180, 170, 160, 150, 300),    // entry above 220
                List.of(180, 170, 160, 150, 140.5))) { // non-integer
            mvc.perform(put("/api/v1/profile")
                            .header("Authorization", "Bearer " + token)
                            .contentType(MediaType.APPLICATION_JSON)
                            .content(json.writeValueAsString(Map.of(
                                    "fields", Map.of("hrZoneThresholds", zones)))))
                    .andExpect(status().isBadRequest());
        }
    }

    @Test
    void put_badDateOfBirth_returns400() throws Exception {
        String token = registerAndGetToken(uniqueEmail("prof-v6@mova.app"));
        for (String dob : List.of("1990-02-30", "12-05-1990", "1990/05/12", "not-a-date")) {
            mvc.perform(put("/api/v1/profile")
                            .header("Authorization", "Bearer " + token)
                            .contentType(MediaType.APPLICATION_JSON)
                            .content(json.writeValueAsString(Map.of(
                                    "fields", Map.of("dateOfBirth", dob)))))
                    .andExpect(status().isBadRequest());
        }
    }

    @Test
    void put_negativeOrFractionalTimestamps_return400() throws Exception {
        String token = registerAndGetToken(uniqueEmail("prof-v7@mova.app"));
        // Negative field timestamp.
        mvc.perform(put("/api/v1/profile")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of(
                                "fields", Map.of("weightKg", 75.5),
                                "fieldTimestamps", Map.of("weightKg", -5L)))))
                .andExpect(status().isBadRequest());
        // Negative updatedAt.
        mvc.perform(put("/api/v1/profile")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of(
                                "fields", Map.of("weightKg", 75.5),
                                "updatedAt", -1L))))
                .andExpect(status().isBadRequest());
        // fieldTimestamps key that is not a known field.
        mvc.perform(put("/api/v1/profile")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of(
                                "fields", Map.of("weightKg", 75.5),
                                "fieldTimestamps", Map.of("nickname", 5L)))))
                .andExpect(status().isBadRequest());
    }

    @Test
    void put_nonObjectBody_returns400() throws Exception {
        String token = registerAndGetToken(uniqueEmail("prof-v8@mova.app"));
        mvc.perform(put("/api/v1/profile")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("[1,2,3]"))
                .andExpect(status().isBadRequest());
    }

    // == Row-level security on user_profile ==

    @Test
    void rls_isolatesUserProfile_atDatabaseLayer() throws Exception {
        String email = uniqueEmail("prof-rls@mova.app");
        String token = registerAndGetToken(email);
        UUID userId = userIdFor(email);
        putProfile(token, Map.of("fields", Map.of("weightKg", 75.5)));

        try (Connection conn = DriverManager.getConnection(JDBC_URL, JDBC_USER, JDBC_PASSWORD)) {
            conn.createStatement().execute("SET ROLE mova_app");

            conn.createStatement().execute("SET app.current_user_id = ''");
            try (var rs = conn.createStatement().executeQuery("SELECT COUNT(*) FROM user_profile")) {
                rs.next();
                assertEquals(0L, rs.getLong(1), "no tenant GUC → RLS denies all rows");
            }

            conn.createStatement().execute("SET app.current_user_id = '" + userId + "'");
            try (var rs = conn.createStatement().executeQuery(
                    "SELECT COUNT(*) FROM user_profile WHERE user_id = '" + userId + "'")) {
                rs.next();
                assertEquals(1L, rs.getLong(1), "tenant GUC → own row visible");
            }

            conn.createStatement().execute("SET app.current_user_id = '" + UUID.randomUUID() + "'");
            try (var rs = conn.createStatement().executeQuery(
                    "SELECT COUNT(*) FROM user_profile WHERE user_id = '" + userId + "'")) {
                rs.next();
                assertEquals(0L, rs.getLong(1), "other tenant → row invisible");
            }
        }
    }

    // == Concurrent merges serialize per account ==

    @Test
    void put_waitsOnAccountRowLock_soConcurrentMergesNeverDropFields() throws Exception {
        String email = uniqueEmail("prof-race@mova.app");
        String token = registerAndGetToken(email);
        UUID userId = userIdFor(email);

        // Seed the profile row first: with a row present the PUT's upsert is a
        // pure UPDATE (no FK FOR KEY SHARE on user_account), so the ONLY thing
        // serializing two concurrent merges is ProfileService.put's own lock.
        // (A first-insert PUT would block on the FK check regardless.)
        assertEquals(200, putProfile(token,
                Map.of("fields", Map.of("sex", "female"))).getResponse().getStatus());

        // Hold the same user_account row lock ProfileService.put takes before
        // read-merge-upsert: a concurrent PUT must BLOCK on it, not read a
        // pre-merge snapshot and clobber the other writer's field on commit.
        try (Connection conn = DriverManager.getConnection(JDBC_URL, JDBC_USER, JDBC_PASSWORD)) {
            conn.setAutoCommit(false);
            conn.createStatement().execute(
                    "SELECT 1 FROM user_account WHERE id = '" + userId + "' FOR UPDATE");

            var done = new java.util.concurrent.CountDownLatch(1);
            var worker = new Thread(() -> {
                try {
                    putProfile(token, Map.of("fields", Map.of("weightKg", 80.0)));
                } catch (Exception ignored) {
                }
                done.countDown();
            });
            worker.start();

            assertFalse(done.await(2, java.util.concurrent.TimeUnit.SECONDS),
                    "PUT returned while the account row lock was held — merge not serialized");
            conn.commit();
            worker.join(15_000);
            assertEquals(0L, done.getCount(), "PUT did not finish after the lock was released");
        }

        mvc.perform(get("/api/v1/profile").header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.fields.weightKg").value(80.0));
    }

    // == GDPR export coverage ==

    @Test
    void adminExport_includesDecryptedProfile() throws Exception {
        String email = uniqueEmail("prof-export@mova.app");
        String token = registerAndGetToken(email);
        UUID userId = userIdFor(email);
        putProfile(token, Map.of(
                "fields", Map.of("weightKg", 75.5, "sex", "nonbinary"),
                "fieldTimestamps", Map.of("weightKg", 200L, "sex", 100L)));

        // Mint an admin JWT — the admin path authenticates the token itself.
        String adminToken = adminJwt.generateAccessToken(
                UUID.randomUUID(), "compliance@mova.app", List.of("SUPER_ADMIN"));

        mvc.perform(get("/api/v1/admin/users/{id}/export", userId)
                        .header("Authorization", "Bearer " + adminToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.profile.fields.weightKg").value(75.5))
                .andExpect(jsonPath("$.data.profile.fields.sex").value("nonbinary"))
                .andExpect(jsonPath("$.data.profile.fieldTimestamps.weightKg").value(200))
                .andExpect(jsonPath("$.data.profile.payload_encrypted").doesNotExist())
                .andExpect(jsonPath("$.data.tableCounts.user_profile").value(1));
    }
}
