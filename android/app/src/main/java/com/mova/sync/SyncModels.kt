package com.mova.sync

import org.json.JSONArray
import org.json.JSONObject

/**
 * Wire DTOs for the hosted sync protocol (see [docs/SYNC_PROTOCOL.md]).
 * All use snake_case column names matching the PostgreSQL schema.
 */
data class SyncAuthResponse(
    val accessToken: String,
    val refreshToken: String,
    /** Server echo of the account identity (present on register/login/oauth). */
    val userId: String? = null,
    val email: String? = null,
    val displayName: String? = null,
    /** Mailbox-control flag — false for password accounts until the emailed
     *  code/link is confirmed. Absent on pre-verification servers → false. */
    val emailVerified: Boolean = false,
)

/**
 * `GET /api/v1/account` response — account info + provider visibility for the
 * unified-profile spec (§3.1). `providers` lists the linked oauth_connection
 * rows; a password-only account returns `[]` (and `hasPassword = true`).
 */
data class SyncAccountInfo(
    val email: String?,
    val displayName: String?,
    /** Null when the response omits the key — callers must not overwrite a cached
     *  true with a default false (Swift decodes `Bool?` for the same reason). */
    val emailVerified: Boolean?,
    /** Null when the response omits the key — callers must not wipe a cached
     *  provider list just because one account payload was partial. */
    val providers: List<String>?,
    val hasPassword: Boolean,
) {
    companion object {
        fun parse(json: JSONObject): SyncAccountInfo {
            val arr = json.optJSONArray("providers")
            val providers = arr?.let {
                (0 until it.length()).map { i -> it.getString(i) }
            }
            return SyncAccountInfo(
                email = json.optString("email").ifBlank { null },
                displayName = json.optString("displayName").ifBlank { null },
                emailVerified = if (json.has("emailVerified")) json.optBoolean("emailVerified") else null,
                providers = providers,
                hasPassword = json.optBoolean("hasPassword", false),
            )
        }
    }
}

data class SyncUploadRequest(
    val table: String,
    val rows: List<Map<String, Any?>>,
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("table", table)
        put("rows", JSONArray().apply { rows.forEach { row -> put(JSONObject(row)) } })
    }
}

data class SyncUploadResponse(
    val table: String,
    val inserted: Int,
) {
    companion object {
        fun parse(json: JSONObject) = SyncUploadResponse(
            table = json.getString("table"),
            inserted = json.getInt("inserted"),
        )
    }
}

data class SyncPullResponse(
    val table: String,
    val since: Long,
    val upTo: Long,
    val rows: List<Map<String, Any?>>,
    val hasMore: Boolean,
) {
    companion object {
        fun parse(json: JSONObject): SyncPullResponse {
            val rowsArr = json.getJSONArray("rows")
            val rows = mutableListOf<Map<String, Any?>>()
            for (i in 0 until rowsArr.length()) {
                val rowObj = rowsArr.getJSONObject(i)
                val row = mutableMapOf<String, Any?>()
                for (key in rowObj.keys()) {
                    row[key] = if (rowObj.isNull(key)) null else rowObj.get(key)
                }
                rows.add(row)
            }
            return SyncPullResponse(
                table = json.getString("table"),
                since = json.optLong("since", 0),
                upTo = json.optLong("upTo", 0),
                rows = rows,
                hasMore = json.optBoolean("hasMore", false),
            )
        }
    }
}

data class SyncTableStatus(
    val table: String,
    val lastUpdatedAt: Long,
    val count: Long,
)

data class SyncStatusResponse(
    val tables: List<SyncTableStatus>,
) {
    companion object {
        fun parse(json: JSONObject): SyncStatusResponse {
            val arr = json.getJSONArray("tables")
            val tables = mutableListOf<SyncTableStatus>()
            for (i in 0 until arr.length()) {
                val t = arr.getJSONObject(i)
                tables.add(SyncTableStatus(
                    table = t.getString("table"),
                    lastUpdatedAt = t.optLong("lastUpdatedAt", 0),
                    count = t.optLong("count", 0),
                ))
            }
            return SyncStatusResponse(tables)
        }
    }
}

/**
 * The sync streams matching the server registry — the original 12 v1 tables
 * plus the Apple-Health-shaped tables the generic bridge can mirror
 * (`apple_daily`, `apple_step_hour`, `metric_series`), which also carry rows
 * written server-side by companion collectors (e.g. the Galaxy Watch bridge).
 * The bridge skips any table absent from the local schema.
 */
object SyncStreams {
    val APPEND = listOf(
        "hr_sample", "rr_interval", "event", "battery",
        "spo2_sample", "skin_temp_sample", "resp_sample", "gravity_sample",
        "apple_step_hour",
    )
    val MUTABLE = listOf(
        "daily_metric", "sleep_session", "workout", "journal",
        "apple_daily", "metric_series",
    )
    val ALL = APPEND + MUTABLE
}
