package com.noop.server.auth;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.noop.server.auth.service.OAuthTokenVerifier;
import com.sun.net.httpserver.HttpServer;
import io.jsonwebtoken.Jwts;
import org.junit.jupiter.api.AfterAll;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;

import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.interfaces.RSAPublicKey;
import java.time.Instant;
import java.util.Base64;
import java.util.Date;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;

/**
 * Proves the OAuthTokenVerifier performs full JWKS signature verification:
 * <ol>
 *   <li>Generates an RSA key pair.</li>
 *   <li>Serves the public key as a JWKS document on a local HTTP server.</li>
 *   <li>Signs a JWT with the private key and verifies the verifier accepts it.</li>
 *   <li>Tampered token (wrong signature) is rejected.</li>
 *   <li>Wrong issuer is rejected.</li>
 *   <li>Wrong audience is rejected.</li>
 *   <li>Expired token is rejected.</li>
 * </ol>
 */
class OAuthJwksVerificationTest {

    private static HttpServer server;
    private static String jwksUrl;
    private static KeyPair keyPair;
    private static final String KID = "test-key-1";
    private static final String ISSUER = "https://test-provider.example.com";
    private static final String AUDIENCE = "test-client-id-123";
    private static final ObjectMapper MAPPER = new ObjectMapper();

    @BeforeAll
    static void startJwksServer() throws Exception {
        // Generate RSA key pair for signing test JWTs.
        KeyPairGenerator gen = KeyPairGenerator.getInstance("RSA");
        gen.initialize(2048);
        keyPair = gen.generateKeyPair();

        // Build the JWKS JSON document from the public key.
        RSAPublicKey pub = (RSAPublicKey) keyPair.getPublic();
        String nB64 = Base64.getUrlEncoder().encodeToString(pub.getModulus().toByteArray());
        String eB64 = Base64.getUrlEncoder().encodeToString(pub.getPublicExponent().toByteArray());
        String jwksJson = MAPPER.writeValueAsString(java.util.Map.of(
                "keys", java.util.List.of(java.util.Map.of(
                        "kty", "RSA", "kid", KID, "alg", "RS256",
                        "n", nB64, "e", eB64))));

        // Start a local HTTP server that serves the JWKS.
        server = HttpServer.create(new java.net.InetSocketAddress(0), 0);
        server.createContext("/jwks", exchange -> {
            byte[] resp = jwksJson.getBytes();
            exchange.getResponseHeaders().set("Content-Type", "application/json");
            exchange.sendResponseHeaders(200, resp.length);
            try (var os = exchange.getResponseBody()) { os.write(resp); }
        });
        server.start();
        jwksUrl = "http://localhost:" + server.getAddress().getPort() + "/jwks";
    }

    @AfterAll
    static void stopJwksServer() {
        if (server != null) server.stop(0);
    }

    private OAuthTokenVerifier verifier() {
        return new OAuthTokenVerifier(
                AUDIENCE, "",      // googleClientId, appleClientId
                jwksUrl, ISSUER,   // googleJwksUri, googleIssuer
                "", "");           // appleJwksUri, appleIssuer
    }

    private String makeJwt(String issuer, String audience, Instant expiry) {
        return Jwts.builder()
                .header().keyId(KID).and()
                .subject("user-123")
                .claim("email", "user@test.example.com")
                .issuer(issuer)
                .audience().add(audience).and()
                .expiration(Date.from(expiry))
                .signWith(keyPair.getPrivate(), Jwts.SIG.RS256)
                .compact();
    }

    @Test
    void validToken_isAccepted() {
        OAuthTokenVerifier v = verifier();
        String jwt = makeJwt(ISSUER, AUDIENCE, Instant.now().plusSeconds(300));
        OAuthTokenVerifier.VerifiedToken result = v.verify("google", jwt);
        assertEquals("user-123", result.providerUserId());
        assertEquals("user@test.example.com", result.email());
    }

    @Test
    void tamperedSignature_isRejected() throws Exception {
        OAuthTokenVerifier v = verifier();
        // Sign with a completely different key pair — the JWKS only has the
        // original key, so signature verification must fail.
        KeyPairGenerator gen = KeyPairGenerator.getInstance("RSA");
        gen.initialize(2048);
        KeyPair wrongKey = gen.generateKeyPair();
        String jwt = Jwts.builder()
                .header().keyId(KID).and()
                .subject("user-123")
                .claim("email", "attacker@test.example.com")
                .issuer(ISSUER)
                .audience().add(AUDIENCE).and()
                .expiration(Date.from(Instant.now().plusSeconds(300)))
                .signWith(wrongKey.getPrivate(), Jwts.SIG.RS256)
                .compact();
        assertThrows(IllegalArgumentException.class, () -> v.verify("google", jwt));
    }

    @Test
    void wrongIssuer_isRejected() {
        OAuthTokenVerifier v = verifier();
        String jwt = makeJwt("https://evil.example.com", AUDIENCE, Instant.now().plusSeconds(300));
        assertThrows(IllegalArgumentException.class, () -> v.verify("google", jwt));
    }

    @Test
    void wrongAudience_isRejected() {
        OAuthTokenVerifier v = verifier();
        String jwt = makeJwt(ISSUER, "wrong-audience", Instant.now().plusSeconds(300));
        assertThrows(IllegalArgumentException.class, () -> v.verify("google", jwt));
    }

    @Test
    void expiredToken_isRejected() {
        OAuthTokenVerifier v = verifier();
        String jwt = makeJwt(ISSUER, AUDIENCE, Instant.now().minusSeconds(60));
        assertThrows(IllegalArgumentException.class, () -> v.verify("google", jwt));
    }
}
