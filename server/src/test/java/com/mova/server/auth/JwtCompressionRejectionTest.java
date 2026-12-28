package com.mova.server.auth;

import com.mova.server.auth.service.JwtService;
import io.jsonwebtoken.JwtException;
import io.jsonwebtoken.Jwts;
import io.jsonwebtoken.security.Keys;
import org.junit.jupiter.api.Test;

import javax.crypto.SecretKey;
import java.nio.charset.StandardCharsets;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;

/**
 * CVE-2026-142242 regression: jjwt's JWE `zip` decompression is unbounded and
 * unpatched through 0.13.0. MOVA's parsers are JWS-only, so every parse site
 * clears the `zip`/`enc`/`key` algorithm collections — a compressed or
 * encrypted token must now fail with {@code UnsupportedJwtException} BEFORE
 * any decompression runs, instead of inflating to an OutOfMemoryError.
 */
class JwtCompressionRejectionTest {

    private static final String SECRET =
            "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

    private final JwtService service = new JwtService(SECRET, 60, 30);

    @Test
    void compressedTokenIsRejected() {
        SecretKey key = Keys.hmacShaKeyFor(SECRET.getBytes(StandardCharsets.UTF_8));
        String compressed = Jwts.builder()
                .subject(UUID.randomUUID().toString())
                .compressWith(Jwts.ZIP.DEF)   // sets the `zip` header + deflates the payload
                .signWith(key)
                .compact();
        JwtException thrown = assertThrows(JwtException.class, () -> service.parseToken(compressed));
        assertTrue(thrown instanceof io.jsonwebtoken.UnsupportedJwtException,
                "expected UnsupportedJwtException, got " + thrown.getClass().getSimpleName());
    }

    @Test
    void plainSignedTokenStillParses() {
        String token = service.generateAccessToken(UUID.randomUUID(), "user@example.com");
        assertDoesNotThrow(() -> service.parseToken(token));
    }
}
