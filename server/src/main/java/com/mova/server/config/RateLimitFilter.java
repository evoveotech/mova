package com.mova.server.config;

import io.github.bucket4j.Bandwidth;
import io.github.bucket4j.Bucket;
import io.github.bucket4j.BucketConfiguration;
import io.github.bucket4j.Refill;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;
import java.time.Duration;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Per-user rate limiting using Bucket4j in-memory tokens.
 * Limits are configurable per endpoint category:
 *   - /api/v1/auth/**    → authPerMinute (default 10)
 *   - /api/v1/sync/upload → uploadPerMinute (default 120)
 *   - /api/v1/sync/pull   → pullPerMinute (default 300)
 *   - /api/v1/backup/**   → backupPerMinute (default 10)
 *   - /api/v1/shared/**   → sharedPerMinute (default 30), keyed by client IP
 *                           (the share-token read is deliberately unauthenticated)
 *
 * For 1M users, replace the in-memory ConcurrentHashMap with a Redis-backed
 * Bucket4j implementation (bucket4j-redis) for distributed rate limiting.
 */
@Component
public class RateLimitFilter extends OncePerRequestFilter {

    private final int authPerMinute;
    private final int uploadPerMinute;
    private final int pullPerMinute;
    private final int backupPerMinute;
    private final int sharedPerMinute;
    private final Map<UUID, Bucket> authBuckets = new ConcurrentHashMap<>();
    private final Map<UUID, Bucket> uploadBuckets = new ConcurrentHashMap<>();
    private final Map<UUID, Bucket> pullBuckets = new ConcurrentHashMap<>();
    private final Map<UUID, Bucket> backupBuckets = new ConcurrentHashMap<>();
    private final Map<UUID, Bucket> sharedBuckets = new ConcurrentHashMap<>();

    public RateLimitFilter(
            @Value("${mova.rate-limit.auth-per-minute:10}") int authPerMinute,
            @Value("${mova.rate-limit.upload-per-minute:120}") int uploadPerMinute,
            @Value("${mova.rate-limit.pull-per-minute:300}") int pullPerMinute,
            @Value("${mova.rate-limit.backup-per-minute:10}") int backupPerMinute,
            @Value("${mova.rate-limit.shared-per-minute:30}") int sharedPerMinute
    ) {
        this.authPerMinute = authPerMinute;
        this.uploadPerMinute = uploadPerMinute;
        this.pullPerMinute = pullPerMinute;
        this.backupPerMinute = backupPerMinute;
        this.sharedPerMinute = sharedPerMinute;
    }

    @Override
    protected void doFilterInternal(HttpServletRequest request,
                                    HttpServletResponse response,
                                    FilterChain filterChain) throws ServletException, IOException {
        String path = request.getRequestURI();

        // Only rate-limit API endpoints
        if (!path.startsWith("/api/v1/")) {
            filterChain.doFilter(request, response);
            return;
        }

        // Auth endpoints are rate-limited by IP (no user ID yet)
        if (path.startsWith("/api/v1/auth/")) {
            String ip = getClientIp(request);
            Bucket bucket = authBuckets.computeIfAbsent(ipToKey(ip),
                    k -> createBucket(authPerMinute));
            if (!bucket.tryConsume(1)) {
                sendRateLimited(response);
                return;
            }
            filterChain.doFilter(request, response);
            return;
        }

        // Public share-viewer reads are rate-limited by IP like /auth — there
        // is no user principal on this path by design (spec 039).
        if (path.startsWith("/api/v1/shared/")) {
            String ip = getClientIp(request);
            Bucket bucket = sharedBuckets.computeIfAbsent(ipToKey(ip),
                    k -> createBucket(sharedPerMinute));
            if (!bucket.tryConsume(1)) {
                sendRateLimited(response);
                return;
            }
            filterChain.doFilter(request, response);
            return;
        }

        // Sync endpoints are rate-limited by user ID (set by JwtAuthFilter)
        var auth = org.springframework.security.core.context.SecurityContextHolder.getContext().getAuthentication();
        if (auth == null || !(auth.getPrincipal() instanceof UUID userId)) {
            filterChain.doFilter(request, response);
            return;
        }

        Bucket bucket;
        if (path.contains("/upload")) {
            bucket = uploadBuckets.computeIfAbsent(userId, k -> createBucket(uploadPerMinute));
        } else if (path.contains("/pull") || path.contains("/status")) {
            bucket = pullBuckets.computeIfAbsent(userId, k -> createBucket(pullPerMinute));
        } else if (path.contains("/backup")) {
            bucket = backupBuckets.computeIfAbsent(userId, k -> createBucket(backupPerMinute));
        } else {
            filterChain.doFilter(request, response);
            return;
        }

        if (!bucket.tryConsume(1)) {
            sendRateLimited(response);
            return;
        }

        filterChain.doFilter(request, response);
    }

    private Bucket createBucket(int permitsPerMinute) {
        Bandwidth limit = Bandwidth.classic(permitsPerMinute, Refill.intervally(permitsPerMinute, Duration.ofMinutes(1)));
        return Bucket.builder().addLimit(limit).build();
    }

    private void sendRateLimited(HttpServletResponse response) throws IOException {
        response.setStatus(HttpStatus.TOO_MANY_REQUESTS.value());
        response.setContentType("application/json");
        response.getWriter().write("{\"error\":\"Rate limit exceeded. Try again in a minute.\"}");
    }

    private String getClientIp(HttpServletRequest request) {
        String xff = request.getHeader("X-Forwarded-For");
        if (xff != null && !xff.isEmpty()) {
            return xff.split(",")[0].trim();
        }
        return request.getRemoteAddr();
    }

    private UUID ipToKey(String ip) {
        return UUID.nameUUIDFromBytes(ip.getBytes());
    }
}
