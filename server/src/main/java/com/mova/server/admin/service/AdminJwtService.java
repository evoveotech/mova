package com.mova.server.admin.service;

import io.jsonwebtoken.Claims;
import io.jsonwebtoken.Jwts;
import io.jsonwebtoken.security.Keys;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;
import javax.crypto.SecretKey;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.Instant;
import java.util.Date;
import java.util.List;
import java.util.UUID;

/**
 * Separate JWT service for admin tokens. Uses the same HMAC key as user JWT
 * but includes a "type": "admin" claim and a "roles" claim to distinguish
 * admin tokens from user tokens and enforce RBAC.
 */
@Service
public class AdminJwtService {

    private final SecretKey key;
    private final Duration accessTokenTtl;

    public AdminJwtService(
            @Value("${mova.jwt.secret}") String secret,
            @Value("${mova.jwt.access-token-ttl-minutes:60}") long accessTtlMinutes
    ) {
        this.key = Keys.hmacShaKeyFor(secret.getBytes(StandardCharsets.UTF_8));
        this.accessTokenTtl = Duration.ofMinutes(accessTtlMinutes);
    }

    public String generateAccessToken(UUID adminId, String email, List<String> roles) {
        Instant now = Instant.now();
        return Jwts.builder()
                .subject(adminId.toString())
                .claim("email", email)
                .claim("type", "admin")
                .claim("roles", roles)
                .issuedAt(Date.from(now))
                .expiration(Date.from(now.plus(accessTokenTtl)))
                .signWith(key)
                .compact();
    }

    public Claims parseToken(String token) {
        return Jwts.parser()
                .verifyWith(key)
                // JWS-only service: disable JWE decryption and the `zip`
                // decompression path — CVE-2026-142242 (unbounded JWE
                // decompression DoS) is unpatched through jjwt 0.13.0, so we
                // reject compressed/encrypted tokens instead of processing them.
                .zip().clear().and()
                .enc().clear().and()
                .key().clear().and()
                .build()
                .parseSignedClaims(token)
                .getPayload();
    }

    @SuppressWarnings("unchecked")
    public List<String> extractRoles(String token) {
        Claims claims = parseToken(token);
        List<?> roles = claims.get("roles", List.class);
        if (roles == null) return List.of();
        return roles.stream().map(Object::toString).toList();
    }

    public UUID extractAdminId(String token) {
        return UUID.fromString(parseToken(token).getSubject());
    }

    public String extractEmail(String token) {
        return parseToken(token).get("email", String.class);
    }

    public boolean isAdminToken(String token) {
        try {
            return "admin".equals(parseToken(token).get("type", String.class));
        } catch (Exception e) {
            return false;
        }
    }
}
