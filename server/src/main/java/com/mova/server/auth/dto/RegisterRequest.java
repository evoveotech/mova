package com.mova.server.auth.dto;

import jakarta.validation.constraints.AssertTrue;
import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;

public record RegisterRequest(
        @Email @NotBlank String email,
        @NotBlank @Size(min = 8, max = 128) String password,
        @Size(max = 255) String displayName,
        // GDPR Art 9(2)(a) + Art 7: the server stores which terms/privacy text the
        // user accepted and the minimum-age attestation, recorded server-side.
        @NotBlank @Size(max = 32) String acceptedTermsVersion,
        @NotBlank @Size(max = 32) String acceptedPrivacyVersion,
        @NotNull @AssertTrue Boolean ageAttested
) {}
