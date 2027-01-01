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

    /** Public header for shared.html — no data payload. `e2e` flags an
     *  owner on the end-to-end tier so the viewer can label why the newest
     *  rows are absent (spec 010). */
    public record SharedMeta(String label, Long createdAt, boolean e2e) {}

    /** Public read payload: 30d day-merged metrics + recent sessions/workouts.
     *  `e2e` = owner has a key bundle — the projection covers only pre-E2E
     *  plaintext history; ciphertext rows are unreadable server-side. */
    public record SharedView(String label, Long createdAt, boolean e2e,
                             List<Map<String, Object>> metrics,
                             List<Map<String, Object>> sleepSessions,
                             List<Map<String, Object>> workouts) {}
}
