package com.mova.server.share.dto;

import java.util.List;
import java.util.Map;

/**
 * DTOs for coach/partner read-sharing (spec 039).
 *
 * The plaintext token appears ONLY in {@link CreatedShare#token} — the list
 * and meta shapes deliberately omit it so a later read can never leak a live
 * capability.
 */
public final class ShareLinkDtos {

    private ShareLinkDtos() {}

    /** POST /api/v1/shares body. Both fields optional. */
    public record CreateShareRequest(String label, Integer expiresInDays) {}

    /** Create response — the only place the plaintext token ever surfaces. */
    public record CreatedShare(String id, String token, String url) {}

    /** Owner-facing link metadata (GET /api/v1/shares row). */
    public record ShareLinkInfo(String id, String label, Long createdAt,
                                Long expiresAt, Long revokedAt,
                                Long lastAccessedAt) {}

    /** Public header for shared.html — no data payload. */
    public record SharedMeta(String label, Long createdAt) {}

    /** Public read payload: 30d day-merged metrics + recent sessions/workouts. */
    public record SharedView(String label, Long createdAt,
                             List<Map<String, Object>> metrics,
                             List<Map<String, Object>> sleepSessions,
                             List<Map<String, Object>> workouts) {}
}
