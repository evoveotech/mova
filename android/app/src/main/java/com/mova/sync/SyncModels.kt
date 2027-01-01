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

// MARK: - E2E ciphertext channel (spec 010)

/** The account's key bundle — salt + phrase-wrapped DEK + KDF params, all
 *  opaque to the server. Presence = "E2E enabled" (GET 404s on the at-rest
 *  tier, so no separate flag exists to drift). */
data class E2eBundle(
    val salt: ByteArray,        // 16 bytes
    val wrappedDek: ByteArray,  // nonce||ct||tag
    val iterations: Int,
    val keyVersion: Int,
    val updatedAt: Long,
) {
    companion object {
        fun parse(json: JSONObject): E2eBundle = E2eBundle(
            salt = java.util.Base64.getDecoder().decode(json.getString("salt")),
            wrappedDek = java.util.Base64.getDecoder().decode(json.getString("wrappedDek")),
            iterations = json.getInt("iterations"),
            keyVersion = json.getInt("keyVersion"),
            updatedAt = json.optLong("updatedAt", 0),
        )
    }
}

/** One encrypted row on the wire: `k` = base64 blind key, `d` = base64
 *  nonce||ciphertext||tag. */
data class E2eRow(val k: String, val d: String) {
    companion object {
        fun parse(json: JSONObject) = E2eRow(json.getString("k"), json.getString("d"))
    }
}

/** Same cursor contract as `SyncPullResponse`; rows are ciphertext envelopes
 *  the client decrypts before handing to `upsertPulledRows`. */
data class E2ePullResponse(
    val table: String,
    val since: Long,
    val upTo: Long,
    val rows: List<E2eRow>,
    val hasMore: Boolean,
) {
    companion object {
        fun parse(json: JSONObject): E2ePullResponse {
            val arr = json.getJSONArray("rows")
            return E2ePullResponse(
                table = json.getString("table"),
                since = json.optLong("since", 0),
                upTo = json.optLong("upTo", 0),
                rows = (0 until arr.length()).map { E2eRow.parse(arr.getJSONObject(it)) },
                hasMore = json.optBoolean("hasMore", false),
            )
        }
    }
}

/**
 * The sync streams matching the server registry — every registered table
 * except `user_profile` (which syncs through the dedicated /api/v1/profile
 * endpoint). Streams a platform doesn't have (e.g. `oura_raw`/`cursors`/
 * `raw_batch` here on Android, `raw_imu_sample` on post-v42 builds) are
 * simply skipped — `PRAGMA table_info` returns no columns and the bridge
 * no-ops. Blob columns cross the wire base64-encoded (ByteArray encodes on
 * upload; pull decodes strings into BLOB-typed columns per PRAGMA).
 * Mirror of iOS `SyncStreams` — keep the two lists identical.
 */
object SyncStreams {
    val APPEND = listOf(
        "hr_sample", "rr_interval", "event", "battery",
        "spo2_sample", "skin_temp_sample", "resp_sample", "gravity_sample",
        "step_sample", "sleep_state_sample", "ppg_hr_sample",
        "apple_step_hour",
        "ppg_waveform_sample", "raw_imu_sample", "v18_aux_sample",
        "ecg_waveform_sample", "raw_batch",
    )
    val MUTABLE = listOf(
        "daily_metric", "sleep_session", "workout", "journal",
        "apple_daily", "metric_series",
        "device", "paired_device", "day_ownership",
        "cursors", "lab_marker", "live_session",
        "dismissed_sleep", "dismissed_workout",
        "coach_message", "score_input_provenance",
        "lift_exercise", "lift_program", "lift_program_item",
        "lift_session", "lift_set",
        "oura_raw", "body_weight_entry",
        "food_entry", "fasting_window",
        "medication", "medication_dose",
    )
    val ALL = APPEND + MUTABLE
}
