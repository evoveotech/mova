package com.noop.server.auth;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.noop.server.BaseIntegrationTest;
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

    @Test
    void register_then_login_returnsTokens() throws Exception {
        String body = json.writeValueAsString(java.util.Map.of(
                "email", "test@noop.app",
                "password", "supersecret",
                "displayName", "Test User"));
        mvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(body))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.accessToken").isNotEmpty())
                .andExpect(jsonPath("$.refreshToken").isNotEmpty())
                .andExpect(jsonPath("$.email").value("test@noop.app"));

        String loginBody = json.writeValueAsString(java.util.Map.of(
                "email", "test@noop.app",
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
                "email", "dup@noop.app",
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
    void login_wrongPassword_returns400() throws Exception {
        String regBody = json.writeValueAsString(java.util.Map.of(
                "email", "wrong@noop.app",
                "password", "correctpass"));
        mvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(regBody))
                .andExpect(status().isOk());

        String loginBody = json.writeValueAsString(java.util.Map.of(
                "email", "wrong@noop.app",
                "password", "wrongpass"));
        mvc.perform(post("/api/v1/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(loginBody))
                .andExpect(status().isBadRequest());
    }

    @Test
    void refresh_returnsNewTokens() throws Exception {
        String regBody = json.writeValueAsString(java.util.Map.of(
                "email", "refresh@noop.app",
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
}
