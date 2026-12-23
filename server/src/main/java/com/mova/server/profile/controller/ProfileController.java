package com.mova.server.profile.controller;

import com.fasterxml.jackson.databind.JsonNode;
import com.mova.server.common.SecurityUtils;
import com.mova.server.profile.dto.ProfileDocument;
import com.mova.server.profile.service.ProfileService;
import lombok.RequiredArgsConstructor;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.UUID;

/**
 * Unified profile endpoints (docs/proposals/unified-profile-sync.md §3.2):
 *
 * <ul>
 *   <li>{@code GET /api/v1/profile} — 200 with the decrypted document, or 404
 *       when the user has never stored one.</li>
 *   <li>{@code PUT /api/v1/profile} — validates the document, applies the
 *       per-field last-write-wins merge against the stored document, persists
 *       the result envelope-encrypted, and returns the merged document.</li>
 * </ul>
 *
 * <p>Requires a valid user access token ({@code anyRequest().authenticated()}
 * in {@code SecurityConfig}); the acting user id comes from the JWT.
 */
@RestController
@RequestMapping("/api/v1/profile")
@RequiredArgsConstructor
public class ProfileController {

    private final ProfileService profileService;

    @GetMapping
    public ResponseEntity<ProfileDocument> get() {
        UUID userId = SecurityUtils.currentUserId();
        return profileService.get(userId)
                .map(ResponseEntity::ok)
                .orElseGet(() -> ResponseEntity.notFound().build());
    }

    @PutMapping
    public ResponseEntity<ProfileDocument> put(@RequestBody JsonNode body) {
        UUID userId = SecurityUtils.currentUserId();
        return ResponseEntity.ok(profileService.put(userId, body));
    }
}
