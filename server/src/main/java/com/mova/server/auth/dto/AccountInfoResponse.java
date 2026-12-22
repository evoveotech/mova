package com.mova.server.auth.dto;

import java.util.List;

/**
 * {@code GET /api/v1/account} response (docs/proposals/unified-profile-sync.md
 * §3.1): account info plus sign-in provider visibility for the unified "You"
 * screen. {@code providers} lists the distinct {@code oauth_connection}
 * providers linked to the account ("google" / "apple"); {@code hasPassword}
 * is true when a password credential exists (a password-only account returns
 * {@code "providers": []}).
 */
public record AccountInfoResponse(
        String email,
        String displayName,
        boolean emailVerified,
        List<String> providers,
        boolean hasPassword) {
}
