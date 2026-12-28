package com.mova.server.auth.service;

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
import java.util.UUID;

@Service
public class JwtService {

    private final SecretKey key;
    private final Duration accessTokenTtl;
    private final Duration refreshTokenTtl;

    public JwtService(
            @Value("${mova.jwt.secret}") String secret,
            @Value("${mova.jwt.access-token-ttl-minutes:60}") long accessTtlMinutes,
            @Value("${mova.jwt.refresh-token-ttl-days:30}") long refreshTtlDays
    ) {
        this.key = Keys.hmacShaKeyFor(secret.getBytes(StandardCharsets.UTF_8));
        this.accessTokenTtl = Duration.ofMinutes(accessTtlMinutes);
        this.refreshTokenTtl = Duration.ofDays(refreshTtlDays);
    }

    public String generateAccessToken(UUID userId, String email) {
        Instant now = Instant.now();
        return Jwts.builder()
                .subject(userId.toString())
                .claim("email", email)
                .claim("type", "access")
                .issuedAt(Date.from(now))
                .expiration(Date.from(now.plus(accessTokenTtl)))
                .signWith(key)
                .compact();
    }

    public String generateRefreshToken(UUID userId) {
        Instant now = Instant.now();
        return Jwts.builder()
                .subject(userId.toString())
                // jti makes each minted refresh token unique — claims alone are
                // deterministic, so two tokens for the same user issued within
                // the same second would otherwise be byte-identical and collide
                // on the token_hash lookup during rotation.
                .id(UUID.randomUUID().toString())
                .claim("type", "refresh")
                .issuedAt(Date.from(now))
                .expiration(Date.from(now.plus(refreshTokenTtl)))
                .signWith(key)
                .compact();
    }

    public Duration getRefreshTokenTtl() {
        return refreshTokenTtl;
    }

    public Claims parseToken(String token) {
        return Jwts.parser()
                .verifyWith(key)
                // JWS-only service: disable JWE decryption and, critically, the
                // `zip` decompression path — CVE-2026-142242 (unbounded JWE
                // decompression DoS) is unpatched through jjwt 0.13.0, so we
                // reject compressed/encrypted tokens instead of processing them.
                .zip().clear().and()
                .enc().clear().and()
                .key().clear().and()
                .build()
                .parseSignedClaims(token)
                .getPayload();
    }

    public UUID extractUserId(String token) {
        return UUID.fromString(parseToken(token).getSubject());
    }

    public boolean isAccessToken(String token) {
        return "access".equals(parseToken(token).get("type", String.class));
    }

    public boolean isRefreshToken(String token) {
        return "refresh".equals(parseToken(token).get("type", String.class));
    }

    public String generatePasswordResetToken(UUID userId) {
        Instant now = Instant.now();
        return Jwts.builder()
                .subject(userId.toString())
                .claim("type", "password_reset")
                .issuedAt(Date.from(now))
                .expiration(Date.from(now.plus(Duration.ofMinutes(15))))
                .signWith(key)
                .compact();
    }
}
