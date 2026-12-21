package com.mova.server.security;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.mova.server.BaseIntegrationTest;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;

import java.sql.Connection;
import java.sql.DriverManager;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * Proves PostgreSQL row-level security (V13) enforces per-user isolation at the
 * database layer, independent of the application's {@code WHERE user_id = ?}
 * filter. Uses a direct (non-pooled) JDBC connection with {@code SET ROLE
 * mova_app} (a non-superuser role subject to RLS) so the role switch does not
 * pollute the HikariCP connection pool. Superusers bypass RLS, so the role
 * switch is essential.
 */
@AutoConfigureMockMvc
class RowLevelSecurityTest extends BaseIntegrationTest {

    @Autowired MockMvc mvc;
    @Autowired ObjectMapper json;
    @Autowired JdbcTemplate jdbc;

    // Env-overridable like BaseIntegrationTest — the self-hosted runner's prod
    // Postgres owns 5432; the CI instance lives on TEST_DB_URL.
    private static final String JDBC_URL = System.getenv().getOrDefault(
            "TEST_DB_URL", "jdbc:postgresql://localhost:5432/mova");
    private static final String JDBC_USER =
            System.getenv().getOrDefault("TEST_DB_USERNAME", "mova");
    private static final String JDBC_PASSWORD =
            System.getenv().getOrDefault("TEST_DB_PASSWORD", "mova");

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
    void rls_blocksCrossUserAccess_atDatabaseLayer() throws Exception {
        // User A uploads a device row via the app (pooled connection, GUC set by
        // TenantAwareDataSource).
        String emailA = uniqueEmail("rls-a@mova.app");
        String tokenA = registerAndGetToken(emailA);
        UUID userA = jdbc.queryForObject(
                "SELECT id FROM user_account WHERE email = ?", UUID.class, emailA);
        String uploadA = json.writeValueAsString(Map.of(
                "table", "device",
                "rows", List.of(Map.of(
                        "id", "dev-rls-a", "name", "A", "first_seen", 1700000000, "last_seen", 1700000100))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + tokenA)
                        .contentType(MediaType.APPLICATION_JSON).content(uploadA))
                .andExpect(status().isOk());

        // User B uploads a device row.
        String emailB = uniqueEmail("rls-b@mova.app");
        String tokenB = registerAndGetToken(emailB);
        UUID userB = jdbc.queryForObject(
                "SELECT id FROM user_account WHERE email = ?", UUID.class, emailB);
        String uploadB = json.writeValueAsString(Map.of(
                "table", "device",
                "rows", List.of(Map.of(
                        "id", "dev-rls-b", "name", "B", "first_seen", 1700000000, "last_seen", 1700000100))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + tokenB)
                        .contentType(MediaType.APPLICATION_JSON).content(uploadB))
                .andExpect(status().isOk());

        // Use a direct (non-pooled) connection as mova_app to verify RLS.
        try (Connection conn = DriverManager.getConnection(JDBC_URL, JDBC_USER, JDBC_PASSWORD)) {
            conn.createStatement().execute("SET ROLE mova_app");

            // No tenant GUC: 0 rows (safe default).
            conn.createStatement().execute("SET app.current_user_id = ''");
            try (var rs = conn.createStatement().executeQuery("SELECT COUNT(*) FROM device")) {
                rs.next();
                assertEquals(0L, rs.getLong(1),
                        "with no tenant GUC set, RLS must deny all rows (safe default)");
            }

            // Tenant = user A: only user A's rows.
            conn.createStatement().execute("SET app.current_user_id = '" + userA + "'");
            try (var rs = conn.createStatement().executeQuery("SELECT id FROM device ORDER BY id")) {
                var ids = new ArrayList<String>();
                while (rs.next()) ids.add(rs.getString(1));
                assertEquals(List.of("dev-rls-a"), ids,
                        "user A must see only their own rows, not user B's");
            }

            // Tenant = user B: only user B's rows.
            conn.createStatement().execute("SET app.current_user_id = '" + userB + "'");
            try (var rs = conn.createStatement().executeQuery("SELECT id FROM device ORDER BY id")) {
                var ids = new ArrayList<String>();
                while (rs.next()) ids.add(rs.getString(1));
                assertEquals(List.of("dev-rls-b"), ids,
                        "user B must see only their own rows, not user A's");
            }
        }
    }

    @Test
    void rls_withCheck_blocksInsertForWrongUser() throws Exception {
        UUID userA = UUID.randomUUID();
        UUID userB = UUID.randomUUID();
        jdbc.update("INSERT INTO user_account (id, email) VALUES (?, ?) ON CONFLICT DO NOTHING",
                userA, uniqueEmail("rls-insert-a@mova.app"));
        jdbc.update("INSERT INTO user_account (id, email) VALUES (?, ?) ON CONFLICT DO NOTHING",
                userB, uniqueEmail("rls-insert-b@mova.app"));

        // As mova_app with tenant = user A, try to insert a row owned by user B.
        try (Connection conn = DriverManager.getConnection(JDBC_URL, JDBC_USER, JDBC_PASSWORD)) {
            conn.createStatement().execute("SET ROLE mova_app");
            conn.createStatement().execute("SET app.current_user_id = '" + userA + "'");
            assertThrows(Exception.class, () -> conn.createStatement().execute(
                    "INSERT INTO device (user_id, id, name, first_seen, last_seen) " +
                    "VALUES ('" + userB + "', 'dev-cross', 'cross', 1700000000, 1700000100)"),
                    "RLS WITH CHECK must reject an insert that assigns a row to a different user");
        }
    }
}
