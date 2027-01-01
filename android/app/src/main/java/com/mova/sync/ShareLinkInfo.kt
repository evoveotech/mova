package com.mova.sync

import org.json.JSONObject

/**
 * `POST /api/v1/shares` response (spec 039): the ONLY payload that ever
 * carries the plaintext token. `url` is the `shared.html#t=…` form — the
 * fragment keeps the token out of server access logs and Referer headers.
 * Swift twin: `CreatedShare` (Strand/Sync/ShareLinkInfo.swift).
 */
data class CreatedShare(
    val id: String,
    val token: String,
    val url: String,
) {
    companion object {
        fun parse(json: JSONObject): CreatedShare = CreatedShare(
            id = json.getString("id"),
            token = json.getString("token"),
            url = json.getString("url"),
        )
    }
}

/**
 * `GET /api/v1/shares` row — owner-facing link metadata. The token is never
 * present: the server stores only its sha256 and returns it once, at create.
 * Timestamps are epoch milliseconds, the sync highwater convention.
 * Swift twin: `ShareLinkInfo` (Strand/Sync/ShareLinkInfo.swift).
 */
data class ShareLinkInfo(
    val id: String,
    val label: String?,
    val createdAt: Long?,
    val expiresAt: Long?,
    val revokedAt: Long?,
    val lastAccessedAt: Long?,
) {
    val isLive: Boolean get() = revokedAt == null

    companion object {
        fun parse(json: JSONObject): ShareLinkInfo = ShareLinkInfo(
            id = json.getString("id"),
            label = json.optString("label").takeIf { it.isNotBlank() },
            createdAt = json.ms("createdAt"),
            expiresAt = json.ms("expiresAt"),
            revokedAt = json.ms("revokedAt"),
            lastAccessedAt = json.ms("lastAccessedAt"),
        )

        private fun JSONObject.ms(key: String): Long? =
            if (has(key) && !isNull(key)) getLong(key) else null
    }
}
