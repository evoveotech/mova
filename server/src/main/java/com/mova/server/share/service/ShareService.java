package com.mova.server.share.service;

import com.mova.server.common.SecurityUtils;
import com.mova.server.security.tenant.TenantContext;
import com.mova.server.share.dto.ShareLinkDtos.CreateShareRequest;
import com.mova.server.share.dto.ShareLinkDtos.CreatedShare;
import com.mova.server.share.dto.ShareLinkDtos.ShareLinkInfo;
import com.mova.server.share.dto.ShareLinkDtos.SharedMeta;
import com.mova.server.share.dto.ShareLinkDtos.SharedView;
import lombok.RequiredArgsConstructor;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.SecureRandom;
import java.sql.Timestamp;
import java.util.Base64;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Coach / partner read-sharing (spec 039).
 *
 * An owner mints a capability URL; anyone holding it reads a fixed, read-only
 * projection of the owner's last 30 days. The plaintext token crosses the wire
 * exactly once (create response) and is stored only as sha256 — a database
 * leak does not leak live links.
 *
 * The public read path resolves the token to an owner, then sets
 * {@link TenantContext} so the V13 row-level-security policies scope every
 * data query to that owner — the same GUC mechanism the authenticated sync
 * path uses. The link lookup itself runs WITHOUT a tenant (share_link is
 * bookkeeping, RLS-excluded by design — see V23).
 */
@Service
@RequiredArgsConstructor
public class ShareService {

    private final JdbcTemplate jdbc;
    private final SecureRandom secureRandom = new SecureRandom();

    /** 404 — the token hash matches no link row at all. */
    public static class ShareNotFoundException extends RuntimeException {
        public ShareNotFoundException(String message) { super(message); }
    }

    /** 410 — the link exists but is revoked or expired. */
    public static class ShareGoneException extends RuntimeException {
        public ShareGoneException(String message) { super(message); }
    }

    // == Owner CRUD (authenticated) ==

    /** Mint a link. Returns the token plaintext exactly once. */
    public CreatedShare create(CreateShareRequest req, String baseUrl) {
        UUID userId = SecurityUtils.currentUserId();
        String label = req.label() == null ? null : req.label().trim();
        if (label != null && label.length() > 80) label = label.substring(0, 80);
        Integer days = req.expiresInDays();
        if (days != null) days = Math.min(Math.max(days, 1), 365);

        byte[] tokenBytes = new byte[32];   // 256-bit capability
        secureRandom.nextBytes(tokenBytes);
        String token = Base64.getUrlEncoder().withoutPadding().encodeToString(tokenBytes);

        UUID id = UUID.randomUUID();
        jdbc.update("""
                INSERT INTO share_link (id, user_id, token_hash, label, expires_at)
                VALUES (?, ?, ?, ?, CASE WHEN ?::int IS NULL THEN NULL
                                         ELSE now() + make_interval(days => ?::int) END)
                """, id, userId, sha256(token.getBytes(java.nio.charset.StandardCharsets.UTF_8)),
                label, days, days);
        return new CreatedShare(id.toString(), token, baseUrl + "/shared.html#t=" + token);
    }

    /** The caller's links, newest first — token never included. */
    public List<ShareLinkInfo> listMine() {
        return jdbc.query("""
                SELECT id, label, created_at, expires_at, revoked_at, last_accessed_at
                FROM share_link WHERE user_id = ?
                ORDER BY created_at DESC
                """, (rs, i) -> new ShareLinkInfo(
                        rs.getString("id"),
                        rs.getString("label"),
                        epochMs(rs.getTimestamp("created_at")),
                        epochMs(rs.getTimestamp("expires_at")),
                        epochMs(rs.getTimestamp("revoked_at")),
                        epochMs(rs.getTimestamp("last_accessed_at"))),
                SecurityUtils.currentUserId());
    }

    /**
     * Revoke one of the caller's links. Idempotent within the owner; a link id
     * that belongs to someone else (or doesn't exist) is 404 — no existence
     * oracle across accounts.
     */
    public void revoke(UUID id) {
        int n = jdbc.update("""
                UPDATE share_link SET revoked_at = COALESCE(revoked_at, now())
                WHERE id = ? AND user_id = ?
                """, id, SecurityUtils.currentUserId());
        if (n == 0) {
            throw new ShareNotFoundException("No such share link");
        }
    }

    // == Public read (token capability) ==

    /** Header info for the viewer page — same 404/410 semantics as the view. */
    public SharedMeta publicMeta(String token) {
        Link link = resolve(token);
        return new SharedMeta(link.label, epochMs(link.createdAt), isE2e(link));
    }

    /**
     * The shared read: resolve token → owner, then run the data queries under
     * the owner's tenant so RLS scopes them exactly like the owner's own
     * session would. last_accessed_at is recorded on every successful read.
     */
    public SharedView publicView(String token) {
        Link link = resolve(token);
        try {
            TenantContext.set(link.userId);
            jdbc.update("UPDATE share_link SET last_accessed_at = now() WHERE id = ?",
                    link.id);
            return new SharedView(link.label, epochMs(link.createdAt),
                    isE2e(link), metrics30d(link.userId),
                    sleepSessions(link.userId, 10), workouts(link.userId, 10));
        } finally {
            TenantContext.clear();
        }
    }

    /** Owner has an e2e_bundle row → the account is on the end-to-end tier
     *  and shared projections only cover pre-E2E plaintext history (spec 010
     *  FR-05 consequence — the viewer labels this rather than silently
     *  truncating). e2e_bundle is RLS-scoped, so this runs under the owner's
     *  tenant. */
    private boolean isE2e(Link link) {
        try {
            TenantContext.set(link.userId);
            Integer n = jdbc.queryForObject(
                    "SELECT count(*) FROM e2e_bundle WHERE user_id = ?",
                    Integer.class, link.userId);
            return n != null && n > 0;
        } finally {
            TenantContext.clear();
        }
    }

    /**
     * Token → live link. Unknown hash 404s; revoked or expired 410s — the two
     * are distinguishable on purpose so the viewer page can say "this link was
     * revoked" rather than pretend the link never existed.
     */
    private Link resolve(String token) {
        if (token == null || token.isBlank()) {
            throw new ShareNotFoundException("No such share link");
        }
        List<Link> links = jdbc.query("""
                SELECT id, user_id, label, created_at, revoked_at, expires_at
                FROM share_link WHERE token_hash = ?
                """, (rs, i) -> new Link(
                        (UUID) rs.getObject("id"),
                        (UUID) rs.getObject("user_id"),
                        rs.getString("label"),
                        rs.getTimestamp("created_at"),
                        rs.getTimestamp("revoked_at"),
                        rs.getTimestamp("expires_at")),
                sha256(token.getBytes(java.nio.charset.StandardCharsets.UTF_8)));
        if (links.isEmpty()) {
            throw new ShareNotFoundException("No such share link");
        }
        Link link = links.get(0);
        if (link.revokedAt != null) {
            throw new ShareGoneException("This share link was revoked");
        }
        if (link.expiresAt != null && link.expiresAt.before(new Timestamp(System.currentTimeMillis()))) {
            throw new ShareGoneException("This share link expired");
        }
        return link;
    }

    // == Owner-scoped data projections (mirror UserDataController) ==

    /**
     * Same day-merge as {@code UserDataController.dailyMetrics}: AVG for
     * scores/vitals, MAX for additive metrics (same body counted twice, not
     * additive), all-NULL days dropped.
     */
    private List<Map<String, Object>> metrics30d(UUID userId) {
        return jdbc.queryForList("""
                SELECT day,
                       AVG(recovery) AS recovery,
                       AVG(strain) AS strain,
                       AVG(avg_hrv) AS avg_hrv,
                       AVG(resting_hr) AS resting_hr,
                       MAX(total_sleep_min) AS total_sleep_min,
                       AVG(efficiency) AS efficiency,
                       MAX(deep_min) AS deep_min,
                       MAX(rem_min) AS rem_min,
                       MAX(light_min) AS light_min,
                       MAX(disturbances) AS disturbances,
                       AVG(spo2_pct) AS spo2_pct,
                       AVG(skin_temp_dev_c) AS skin_temp_dev_c,
                       AVG(resp_rate_bpm) AS resp_rate_bpm,
                       MAX(steps) AS steps,
                       MAX(active_kcal_est) AS active_kcal_est,
                       MAX(exercise_count) AS exercise_count
                FROM daily_metric
                WHERE user_id = ? AND day >= to_char(now() - interval '30 days', 'YYYY-MM-DD')
                GROUP BY day
                HAVING COALESCE(
                    AVG(recovery), AVG(strain), AVG(avg_hrv), AVG(resting_hr), AVG(efficiency),
                    AVG(spo2_pct), AVG(skin_temp_dev_c), AVG(resp_rate_bpm),
                    MAX(total_sleep_min), MAX(deep_min), MAX(rem_min), MAX(light_min),
                    MAX(disturbances), MAX(steps), MAX(active_kcal_est), MAX(exercise_count)
                ) IS NOT NULL
                ORDER BY day ASC
                """, userId);
    }

    /** Same ≥50%-overlap collapse as UserDataController.sleepSessions. */
    private List<Map<String, Object>> sleepSessions(UUID userId, int limit) {
        return jdbc.queryForList("""
                SELECT device_id, start_ts, end_ts, efficiency, resting_hr, avg_hrv,
                       stages_json, start_ts_adjusted
                FROM sleep_session s
                WHERE s.user_id = ?
                  AND NOT EXISTS (
                      SELECT 1 FROM sleep_session o
                      WHERE o.user_id = s.user_id
                        AND o.start_ts < s.end_ts AND o.end_ts > s.start_ts
                        AND LEAST(o.end_ts, s.end_ts) - GREATEST(o.start_ts, s.start_ts)
                            >= 0.5 * LEAST(o.end_ts - o.start_ts, s.end_ts - s.start_ts)
                        AND (o.user_edited, o.end_ts - o.start_ts,
                             (o.stages_json IS NOT NULL), (o.device_id LIKE '%-mova'),
                             o.end_ts, o.device_id)
                          > (s.user_edited, s.end_ts - s.start_ts,
                             (s.stages_json IS NOT NULL), (s.device_id LIKE '%-mova'),
                             s.end_ts, s.device_id)
                  )
                ORDER BY start_ts DESC
                LIMIT ?
                """, userId, limit);
    }

    private List<Map<String, Object>> workouts(UUID userId, int limit) {
        return jdbc.queryForList("""
                SELECT device_id, start_ts, end_ts, sport, source, duration_s,
                       energy_kcal, avg_hr, max_hr, strain, distance_m, zones_json
                FROM workout
                WHERE user_id = ?
                ORDER BY start_ts DESC
                LIMIT ?
                """, userId, limit);
    }

    private record Link(UUID id, UUID userId, String label,
                        Timestamp createdAt, Timestamp revokedAt,
                        Timestamp expiresAt) {}

    private static Long epochMs(Timestamp ts) {
        return ts == null ? null : ts.toInstant().toEpochMilli();
    }

    private static byte[] sha256(byte[] body) {
        try {
            return MessageDigest.getInstance("SHA-256").digest(body);
        } catch (NoSuchAlgorithmException e) {
            throw new IllegalStateException(e);
        }
    }
}
