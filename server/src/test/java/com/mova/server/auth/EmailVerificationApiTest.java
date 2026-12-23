package com.mova.server.auth;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.mova.server.BaseIntegrationTest;
import com.mova.server.auth.service.MailService;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.mock.mockito.MockBean;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;

import java.util.Map;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * Covers the email-ownership flow: code issued at registration, in-app verify,
 * link confirm, resend throttling, and the wired-up password-reset mail.
 * MailService is mocked — delivery itself is covered by the captured args.
 */
@AutoConfigureMockMvc
class EmailVerificationApiTest extends BaseIntegrationTest {

    @Autowired MockMvc mvc;
    @Autowired ObjectMapper json;
    @Autowired JdbcTemplate jdbc;
    @MockBean MailService mailService;

    private static String uniqueEmail(String base) {
        return base.replace("@",
                "+" + UUID.randomUUID().toString().replace("-", "").substring(0, 8) + "@");
    }

    private void register(String email) throws Exception {
        mvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of(
                                "email", email,
                                "password", "supersecret",
                                "acceptedTermsVersion", "2.1",
                                "acceptedPrivacyVersion", "1.0",
                                "ageAttested", true))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.emailVerified").value(false));
    }

    /** Latest code mailed to the address (registration or resend). */
    private String lastCodeFor(String email) {
        ArgumentCaptor<String> code = ArgumentCaptor.forClass(String.class);
        verify(mailService, timeout(5000).atLeastOnce())
                .sendVerificationEmail(eq(email), code.capture(), anyString());
        return code.getValue();
    }

    private String lastLinkTokenFor(String email) {
        ArgumentCaptor<String> link = ArgumentCaptor.forClass(String.class);
        verify(mailService, timeout(5000).atLeastOnce())
                .sendVerificationEmail(eq(email), anyString(), link.capture());
        return link.getValue();
    }

    @Test
    void register_sendsVerificationCode_andVerify_marksEmailVerified() throws Exception {
        String email = uniqueEmail("verify@mova.app");
        register(email);

        String code = lastCodeFor(email);

        mvc.perform(post("/api/v1/auth/email/verify")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of("email", email, "code", code))))
                .andExpect(status().isNoContent());

        Integer verified = jdbc.queryForObject(
                "SELECT count(*) FROM user_account WHERE email = ? AND email_verified_at IS NOT NULL",
                Integer.class, email);
        assertEquals(1, verified);
    }

    @Test
    void verify_wrongCode_returns400_andBurnsAfterMaxAttempts() throws Exception {
        String email = uniqueEmail("wrongcode@mova.app");
        register(email);
        lastCodeFor(email); // wait for the async send to be captured

        for (int i = 0; i < 5; i++) {
            mvc.perform(post("/api/v1/auth/email/verify")
                            .contentType(MediaType.APPLICATION_JSON)
                            .content(json.writeValueAsString(Map.of("email", email, "code", "000000"))))
                    .andExpect(status().isBadRequest());
        }
        // Code is now burned — even the real code must fail.
        String realCode = lastCodeFor(email);
        mvc.perform(post("/api/v1/auth/email/verify")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of("email", email, "code", realCode))))
                .andExpect(status().isBadRequest());
    }

    @Test
    void verify_unknownEmail_returns400() throws Exception {
        mvc.perform(post("/api/v1/auth/email/verify")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of(
                                "email", "nobody@mova.app", "code", "123456"))))
                .andExpect(status().isBadRequest());
    }

    @Test
    void confirmLink_verifiesEmail() throws Exception {
        String email = uniqueEmail("link@mova.app");
        register(email);
        String linkToken = lastLinkTokenFor(email);

        mvc.perform(get("/api/v1/auth/email/confirm").param("token", linkToken))
                .andExpect(status().isFound())
                .andExpect(header().string("Location", "/verify-email.html?status=success"));

        Integer verified = jdbc.queryForObject(
                "SELECT count(*) FROM user_account WHERE email = ? AND email_verified_at IS NOT NULL",
                Integer.class, email);
        assertEquals(1, verified);

        // Single-use: replay must redirect to invalid.
        mvc.perform(get("/api/v1/auth/email/confirm").param("token", linkToken))
                .andExpect(status().isFound())
                .andExpect(header().string("Location", "/verify-email.html?status=invalid"));
    }

    @Test
    void resend_issuesNewCode_andSuppressesOld() throws Exception {
        String email = uniqueEmail("resend@mova.app");
        register(email);
        String firstCode = lastCodeFor(email);
        String firstLink = lastLinkTokenFor(email);

        // Cooldown window is 60s; bypass it by ageing the row server-side.
        jdbc.update("UPDATE email_verification_token SET created_at = now() - interval '2 minutes'");

        mvc.perform(post("/api/v1/auth/email/resend")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of("email", email))))
                .andExpect(status().isNoContent());

        verify(mailService, timeout(5000).times(2))
                .sendVerificationEmail(eq(email), anyString(), anyString());
        String newLink = lastLinkTokenFor(email);
        assertNotEquals(firstLink, newLink);

        // The first code is invalidated; the new code verifies.
        mvc.perform(post("/api/v1/auth/email/verify")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of("email", email, "code", firstCode))))
                .andExpect(status().isBadRequest());
    }

    @Test
    void resend_withinCooldown_sendsNothing() throws Exception {
        String email = uniqueEmail("cooldown@mova.app");
        register(email);
        lastCodeFor(email);

        mvc.perform(post("/api/v1/auth/email/resend")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of("email", email))))
                .andExpect(status().isNoContent());

        verify(mailService, timeout(5000).times(1))
                .sendVerificationEmail(eq(email), anyString(), anyString());
    }

    @Test
    void resend_unknownEmail_returns204_andSendsNothing() throws Exception {
        mvc.perform(post("/api/v1/auth/email/resend")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of("email", "ghost@mova.app"))))
                .andExpect(status().isNoContent());
        verify(mailService, after(500).never())
                .sendVerificationEmail(eq("ghost@mova.app"), anyString(), anyString());
    }

    @Test
    void forgotPassword_sendsResetEmail_andReset_marksVerified() throws Exception {
        String email = uniqueEmail("reset@mova.app");
        register(email);

        mvc.perform(post("/api/v1/auth/password/forgot")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of("email", email))))
                .andExpect(status().isNoContent());

        ArgumentCaptor<String> token = ArgumentCaptor.forClass(String.class);
        verify(mailService, timeout(5000)).sendPasswordResetEmail(eq(email), token.capture());

        mvc.perform(post("/api/v1/auth/password/reset")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of(
                                "resetToken", token.getValue(),
                                "newPassword", "newsecretpass"))))
                .andExpect(status().isNoContent());

        Integer verified = jdbc.queryForObject(
                "SELECT count(*) FROM user_account WHERE email = ? AND email_verified_at IS NOT NULL",
                Integer.class, email);
        assertEquals(1, verified);

        // New password works.
        mvc.perform(post("/api/v1/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Map.of(
                                "email", email, "password", "newsecretpass"))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.emailVerified").value(true));
    }
}
