package com.mova.server.auth;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.mova.server.BaseIntegrationTest;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

@AutoConfigureMockMvc
class AuthApiTest extends BaseIntegrationTest {

    @Autowired
    MockMvc mvc;
    @Autowired
    ObjectMapper json;

    /** Unique-per-run address — the test DB is persistent, so fixed emails collide
     *  with earlier runs ("Email already registered" → 400). */
    private static String uniqueEmail(String base) {
        return base.replace("@",
                "+" + java.util.UUID.randomUUID().toString().replace("-", "").substring(0, 8) + "@");
    }

    @Test
    void register_then_login_returnsTokens() throws Exception {
        String email = uniqueEmail("test@mova.app");
        String body = json.writeValueAsString(java.util.Map.of(
                "email", email,
                "password", "supersecret",
                "displayName", "Test User"));
        mvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(body))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.accessToken").isNotEmpty())
                .andExpect(jsonPath("$.refreshToken").isNotEmpty())
                .andExpect(jsonPath("$.email").value(email));

        String loginBody = json.writeValueAsString(java.util.Map.of(
                "email", email,
                "password", "supersecret"));
        mvc.perform(post("/api/v1/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(loginBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.accessToken").isNotEmpty());
    }

    @Test
    void register_duplicateEmail_returns400() throws Exception {
        String body = json.writeValueAsString(java.util.Map.of(
                "email", uniqueEmail("dup@mova.app"),
                "password", "supersecret"));
        mvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(body))
                .andExpect(status().isOk());

        mvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(body))
                .andExpect(status().isBadRequest());
    }

    @Test
    void login_wrongPassword_returns401() throws Exception {
        String email = uniqueEmail("wrong@mova.app");
        String regBody = json.writeValueAsString(java.util.Map.of(
                "email", email,
                "password", "correctpass"));
        mvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(regBody))
                .andExpect(status().isOk());

        String loginBody = json.writeValueAsString(java.util.Map.of(
                "email", email,
                "password", "wrongpass"));
        mvc.perform(post("/api/v1/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(loginBody))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void login_emailIsCaseInsensitive() throws Exception {
        String email = uniqueEmail("case@mova.app");
        String regBody = json.writeValueAsString(java.util.Map.of(
                "email", email.toUpperCase(java.util.Locale.ROOT),
                "password", "correctpass"));
        mvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(regBody))
                .andExpect(status().isOk());

        String loginBody = json.writeValueAsString(java.util.Map.of(
                "email", email,
                "password", "correctpass"));
        mvc.perform(post("/api/v1/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(loginBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.email").value(email));
    }

    @Test
    void refresh_returnsNewTokens() throws Exception {
        String regBody = json.writeValueAsString(java.util.Map.of(
                "email", uniqueEmail("refresh@mova.app"),
                "password", "supersecret"));
        MvcResult result = mvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(regBody))
                .andExpect(status().isOk())
                .andReturn();

        String refreshToken = json.readTree(result.getResponse().getContentAsString())
                .get("refreshToken").asText();

        String refreshBody = json.writeValueAsString(java.util.Map.of(
                "refreshToken", refreshToken));
        mvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(refreshBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.accessToken").isNotEmpty());
    }

    @Test
    void refresh_reusedRevokedToken_returns401() throws Exception {
        String regBody = json.writeValueAsString(java.util.Map.of(
                "email", uniqueEmail("reuse@mova.app"),
                "password", "supersecret"));
        MvcResult result = mvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(regBody))
                .andExpect(status().isOk())
                .andReturn();

        String refreshToken = json.readTree(result.getResponse().getContentAsString())
                .get("refreshToken").asText();
        String refreshBody = json.writeValueAsString(java.util.Map.of(
                "refreshToken", refreshToken));

        // First use rotates and revokes the token — must succeed.
        mvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(refreshBody))
                .andExpect(status().isOk());

        // Reuse of the now-revoked token is a 401 → the client re-authenticates.
        mvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(refreshBody))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void refresh_malformedToken_returns401() throws Exception {
        String refreshBody = json.writeValueAsString(java.util.Map.of(
                "refreshToken", "not.a.jwt"));
        mvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(refreshBody))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void refresh_accessTokenRejected_returns401() throws Exception {
        // An access token must not be usable as a refresh token.
        String regBody = json.writeValueAsString(java.util.Map.of(
                "email", uniqueEmail("accesstoken@mova.app"),
                "password", "supersecret"));
        MvcResult result = mvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(regBody))
                .andExpect(status().isOk())
                .andReturn();

        String accessToken = json.readTree(result.getResponse().getContentAsString())
                .get("accessToken").asText();
        String refreshBody = json.writeValueAsString(java.util.Map.of(
                "refreshToken", accessToken));
        mvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(refreshBody))
                .andExpect(status().isUnauthorized());
    }
}
