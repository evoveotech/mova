package com.mova.server.auth.dto;

import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

public record OAuthLoginRequest(
        @NotBlank String provider,   // "google" | "apple"
        @NotBlank String idToken,    // provider's OIDC ID token
        @Email String email,         // email from the ID token (for account creation)
        // Required only when the sign-in CREATES an account (same consent record as
        // password registration — GDPR Art 9(2)(a)). Ignored for existing accounts.
        @Size(max = 32) String acceptedTermsVersion,
        @Size(max = 32) String acceptedPrivacyVersion,
        Boolean ageAttested
) {}
