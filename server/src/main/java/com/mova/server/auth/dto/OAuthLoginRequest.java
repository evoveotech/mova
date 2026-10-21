package com.mova.server.auth.dto;

import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;

public record OAuthLoginRequest(
        @NotBlank String provider,   // "google" | "apple"
        @NotBlank String idToken,    // provider's OIDC ID token
        @Email String email          // email from the ID token (for account creation)
) {}
