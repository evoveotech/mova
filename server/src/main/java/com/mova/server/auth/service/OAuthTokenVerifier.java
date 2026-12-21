package com.mova.server.auth.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import io.jsonwebtoken.Claims;
import io.jsonwebtoken.Jws;
import io.jsonwebtoken.Jwts;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

import java.math.BigInteger;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.security.KeyFactory;
import java.security.PublicKey;
import java.security.spec.RSAPublicKeySpec;
import java.time.Duration;
import java.util.Base64;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Verifies OIDC ID tokens from mobile sign-in providers (Google / Apple).
 *
 * <p>The mobile clients perform the OAuth 2.1 + PKCE flow natively and send the
 * provider-issued ID token here. This verifier:
 * <ol>
 *   <li>Fetches the provider's JWKS (cached with a 1-hour TTL).</li>
 *   <li>Constructs the RSA public key matching the JWT's {@code kid} header.</li>
 *   <li>Verifies the JWT signature using JJWT (rejects forged/tampered tokens).</li>
 *   <li>Validates the issuer, audience, and expiry claims.</li>
 * </ol>
 *
 * <p>A token whose signature, issuer, audience, or expiry does not match is
 * rejected before any claim is trusted. This is the server-side half of the
 * OIDC contract; the client-side half (PKCE) prevents token interception during
 * the authorization-code exchange.
 */
@Service
@Slf4j
public class OAuthTokenVerifier {

    private static final ObjectMapper MAPPER = new ObjectMapper();
    // 5s suits production; slow CI hosts (e.g. the 1 GB self-hosted runner)
    // can raise it via MOVA_OAUTH_JWKS_TIMEOUT_S without touching prod.
    private static final long JWKS_TIMEOUT_S = Long.parseLong(
            System.getenv().getOrDefault("MOVA_OAUTH_JWKS_TIMEOUT_S", "5"));
    private static final HttpClient HTTP = HttpClient.newBuilder()
            .connectTimeout(Duration.ofSeconds(JWKS_TIMEOUT_S))
            .build();

    private static final String GOOGLE_JWKS_URI = "https://www.googleapis.com/oauth2/v3/certs";
    private static final String GOOGLE_ISSUER = "https://accounts.google.com";
    private static final String APPLE_JWKS_URI = "https://appleid.apple.com/auth/keys";
    private static final String APPLE_ISSUER = "https://appleid.apple.com";

    private final String googleClientId;
    private final String appleClientId;
    private final String googleJwksUri;
    private final String googleIssuer;
    private final String appleJwksUri;
    private final String appleIssuer;
    private final Map<String, JwksCache> jwksCache = new ConcurrentHashMap<>();

    public OAuthTokenVerifier(
            @Value("${mova.oauth.google-client-id:}") String googleClientId,
            @Value("${mova.oauth.apple-client-id:}") String appleClientId,
            @Value("${mova.oauth.google-jwks-uri:" + GOOGLE_JWKS_URI + "}") String googleJwksUri,
            @Value("${mova.oauth.google-issuer:" + GOOGLE_ISSUER + "}") String googleIssuer,
            @Value("${mova.oauth.apple-jwks-uri:" + APPLE_JWKS_URI + "}") String appleJwksUri,
            @Value("${mova.oauth.apple-issuer:" + APPLE_ISSUER + "}") String appleIssuer) {
        this.googleClientId = googleClientId;
        this.appleClientId = appleClientId;
        this.googleJwksUri = googleJwksUri;
        this.googleIssuer = googleIssuer;
        this.appleJwksUri = appleJwksUri;
        this.appleIssuer = appleIssuer;
    }

    public VerifiedToken verify(String provider, String idToken) {
        if (idToken == null || idToken.isBlank()) {
            throw new IllegalArgumentException("Missing ID token");
        }
        String jwksUri;
        String issuer;
        String expectedAudience;
        switch (provider == null ? "" : provider.toLowerCase()) {
            case "google" -> {
                jwksUri = googleJwksUri;
                issuer = googleIssuer;
                expectedAudience = googleClientId;
            }
            case "apple" -> {
                jwksUri = appleJwksUri;
                issuer = appleIssuer;
                expectedAudience = appleClientId;
            }
            default -> throw new IllegalArgumentException("Unsupported provider: " + provider);
        }

        // Parse the JWT header to get the kid, then verify the signature.
        String[] parts = idToken.split("\\.");
        if (parts.length < 2) {
            throw new IllegalArgumentException("Malformed ID token");
        }
        JsonNode header = decodeSegment(parts[0]);
        String kid = text(header, "kid");
        if (kid == null || kid.isBlank()) {
            throw new IllegalArgumentException("ID token missing 'kid' header");
        }

        PublicKey signingKey = resolveSigningKey(provider, jwksUri, kid);
        Jws<Claims> jws;
        try {
            var parser = Jwts.parser()
                    .verifyWith(signingKey)
                    .requireIssuer(issuer);
            if (expectedAudience != null && !expectedAudience.isBlank()) {
                parser.requireAudience(expectedAudience);
            }
            jws = parser.build().parseSignedClaims(idToken);
        } catch (Exception e) {
            throw new IllegalArgumentException("ID token verification failed: " + e.getMessage(), e);
        }

        Claims claims = jws.getPayload();
        String providerUserId = claims.getSubject();
        String email = claims.get("email", String.class);
        if (providerUserId == null || providerUserId.isBlank()) {
            throw new IllegalArgumentException("ID token missing 'sub' claim");
        }
        return new VerifiedToken(providerUserId, email);
    }

    /** Fetches (and caches) the JWKS and constructs the RSA public key for kid. */
    private PublicKey resolveSigningKey(String provider, String jwksUri, String kid) {
        JwksCache cache = jwksCache.computeIfAbsent(provider, k -> new JwksCache());
        JsonNode key = cache.getKey(kid);
        if (key == null) {
            key = fetchJwksAndFindKey(jwksUri, kid);
            if (key == null) {
                throw new IllegalArgumentException("No JWKS key found for kid: " + kid);
            }
            cache.put(kid, key);
        }
        return buildRsaPublicKey(key);
    }

    private JsonNode fetchJwksAndFindKey(String jwksUri, String kid) {
        try {
            HttpRequest req = HttpRequest.newBuilder(URI.create(jwksUri))
                    .timeout(Duration.ofSeconds(JWKS_TIMEOUT_S))
                    .GET().build();
            HttpResponse<String> resp = HTTP.send(req, HttpResponse.BodyHandlers.ofString());
            if (resp.statusCode() != 200) {
                throw new IllegalStateException("JWKS fetch failed: HTTP " + resp.statusCode());
            }
            JsonNode jwks = MAPPER.readTree(resp.body());
            for (JsonNode key : jwks.path("keys")) {
                if (kid.equals(text(key, "kid")) && "RSA".equals(text(key, "kty"))) {
                    return key;
                }
            }
            return null;
        } catch (Exception e) {
            throw new IllegalStateException("Failed to fetch JWKS from " + jwksUri, e);
        }
    }

    private static PublicKey buildRsaPublicKey(JsonNode jwk) {
        try {
            String nB64 = text(jwk, "n");
            String eB64 = text(jwk, "e");
            if (nB64 == null || eB64 == null) {
                throw new IllegalArgumentException("JWK missing n/e parameters");
            }
            BigInteger n = new BigInteger(1, Base64.getUrlDecoder().decode(nB64));
            BigInteger e = new BigInteger(1, Base64.getUrlDecoder().decode(eB64));
            return KeyFactory.getInstance("RSA")
                    .generatePublic(new RSAPublicKeySpec(n, e));
        } catch (Exception ex) {
            throw new IllegalStateException("Failed to build RSA public key from JWK", ex);
        }
    }

    private static JsonNode decodeSegment(String b64url) {
        try {
            byte[] json = Base64.getUrlDecoder().decode(b64url);
            return MAPPER.readTree(json);
        } catch (Exception e) {
            throw new IllegalArgumentException("Invalid ID token encoding", e);
        }
    }

    private static String text(JsonNode node, String field) {
        JsonNode v = node.get(field);
        return v == null || v.isNull() ? null : v.asText();
    }

    public record VerifiedToken(String providerUserId, String email) {}

    /** Simple JWKS cache with a 1-hour TTL. */
    private static final class JwksCache {
        private final Map<String, JsonNode> keys = new ConcurrentHashMap<>();
        private volatile long fetchedAt = 0;
        private static final long TTL_MS = 3_600_000;

        JsonNode getKey(String kid) {
            if (System.currentTimeMillis() - fetchedAt > TTL_MS) {
                keys.clear();
                fetchedAt = System.currentTimeMillis();
                return null;
            }
            return keys.get(kid);
        }

        void put(String kid, JsonNode key) {
            keys.put(kid, key);
            fetchedAt = System.currentTimeMillis();
        }
    }
}
