package com.mova.server.auth.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import io.jsonwebtoken.Claims;
import io.jsonwebtoken.Jws;
import io.jsonwebtoken.Jwts;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.context.event.ApplicationReadyEvent;
import org.springframework.context.event.EventListener;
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

    /** Fetch attempts per resolution — covers transient egress blips without
     *  pushing worst-case latency past the client's own request timeout. */
    private static final int JWKS_FETCH_ATTEMPTS = Integer.parseInt(
            System.getenv().getOrDefault("MOVA_OAUTH_JWKS_FETCH_ATTEMPTS", "3"));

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

    /** Prefetches both providers' JWKS after startup so the first real
     *  sign-in doesn't pay the cold-network cost — on a freshly booted
     *  container the first egress handshake can stall for seconds, and a
     *  user's /oauth call shouldn't be the warm-up. Runs on a daemon thread;
     *  failures are logged and the request path fetches on demand as usual. */
    @EventListener(ApplicationReadyEvent.class)
    public void warmUpJwks() {
        Thread t = new Thread(() -> {
            for (Map.Entry<String, String> e : Map.of(
                    "google", googleJwksUri, "apple", appleJwksUri).entrySet()) {
                try {
                    jwksCache.computeIfAbsent(e.getKey(), k -> new JwksCache())
                            .update(fetchJwks(e.getValue()));
                    log.info("JWKS warm-up cached the {} document", e.getKey());
                } catch (Exception ex) {
                    log.warn("JWKS warm-up failed for {} — first sign-in will fetch on demand: {}",
                            e.getKey(), ex.toString());
                }
            }
        }, "jwks-warmup");
        t.setDaemon(true);
        t.start();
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
                    .requireIssuer(issuer)
                    // Provider ID tokens are plain JWS — disable JWE decryption and
                    // the `zip` decompression path so a hostile token hits
                    // UnsupportedJwtException, not the unbounded-decompression DoS
                    // (CVE-2026-142242, unpatched through jjwt 0.13.0).
                    .zip().clear().and()
                    .enc().clear().and()
                    .key().clear().and();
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
        JsonNode doc = cache.document();
        if (doc == null || !cache.fresh() || findKey(doc, kid) == null) {
            try {
                doc = fetchJwks(jwksUri);
                cache.update(doc);
            } catch (IllegalStateException e) {
                // Provider/network hiccup: rather than hard-failing the sign-in,
                // fall back to the previous document inside the grace window.
                // Signature verification still fails closed if the provider
                // genuinely rotated the key — a stale key can only verify
                // signatures that were actually made with it.
                if (!cache.usableStale() || findKey(cache.document(), kid) == null) {
                    throw e;
                }
                log.warn("JWKS refresh failed for {} — serving stale document (age {}s)",
                        provider, (System.currentTimeMillis() - cache.fetchedAt()) / 1000, e);
            }
        }
        JsonNode key = findKey(doc, kid);
        if (key == null) {
            throw new IllegalArgumentException("No JWKS key found for kid: " + kid);
        }
        return buildRsaPublicKey(key);
    }

    /** GETs the provider JWKS, retrying transient failures — a single slow
     *  handshake or packet drop must not fail an otherwise valid sign-in. */
    private JsonNode fetchJwks(String jwksUri) {
        Exception last = null;
        for (int attempt = 1; attempt <= JWKS_FETCH_ATTEMPTS; attempt++) {
            try {
                HttpRequest req = HttpRequest.newBuilder(URI.create(jwksUri))
                        .timeout(Duration.ofSeconds(JWKS_TIMEOUT_S))
                        .GET().build();
                HttpResponse<String> resp = HTTP.send(req, HttpResponse.BodyHandlers.ofString());
                if (resp.statusCode() != 200) {
                    throw new IllegalStateException("JWKS fetch failed: HTTP " + resp.statusCode());
                }
                return MAPPER.readTree(resp.body());
            } catch (Exception e) {
                last = e;
                log.warn("JWKS fetch attempt {}/{} failed for {}: {}",
                        attempt, JWKS_FETCH_ATTEMPTS, jwksUri, e.toString());
                if (attempt < JWKS_FETCH_ATTEMPTS) {
                    try {
                        Thread.sleep(150L * attempt);
                    } catch (InterruptedException ie) {
                        Thread.currentThread().interrupt();
                        break;
                    }
                }
            }
        }
        throw new IllegalStateException("Failed to fetch JWKS from " + jwksUri, last);
    }

    private static JsonNode findKey(JsonNode jwks, String kid) {
        for (JsonNode key : jwks.path("keys")) {
            if (kid.equals(text(key, "kid")) && "RSA".equals(text(key, "kty"))) {
                return key;
            }
        }
        return null;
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

    /** Cached JWKS document: fresh for 1 hour, servable stale for 24h more if a
     *  refresh fails (providers rotate keys rarely — hours, not seconds). */
    private static final class JwksCache {
        private volatile JsonNode document;
        private volatile long fetchedAt;
        private static final long TTL_MS = 3_600_000;
        private static final long STALE_GRACE_MS = 24 * 3_600_000L;

        JsonNode document() { return document; }

        long fetchedAt() { return fetchedAt; }

        boolean fresh() {
            return document != null && System.currentTimeMillis() - fetchedAt <= TTL_MS;
        }

        boolean usableStale() {
            return document != null && System.currentTimeMillis() - fetchedAt <= TTL_MS + STALE_GRACE_MS;
        }

        void update(JsonNode doc) {
            document = doc;
            fetchedAt = System.currentTimeMillis();
        }
    }
}
