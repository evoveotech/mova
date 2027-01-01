package com.mova.sync

import android.os.SystemClock
import kotlinx.coroutines.delay
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.util.Base64
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/**
 * OkHttp transport for the hosted sync API. Handles auth headers, the
 * `MOVA-Sync-Version` header, and 401 → refresh-token rotation. No redirects
 * are followed (security: never follow a server redirect for health data).
 *
 * A 401 response triggers a single refresh attempt via [SyncAuthManager]; a
 * second 401 forces re-authentication (tokens cleared, sync goes dormant).
 */
class SyncHttpClient(
    private val auth: SyncAuthManager,
    private val config: SyncConfig,
    private val client: OkHttpClient = defaultClient(config.timeoutSeconds),
) {

    private val json = "application/json; charset=utf-8".toMediaType()
    private val octetStream = "application/octet-stream".toMediaType()

    /**
     * Registration REQUIRES the clickwrap consents — the server rejects the
     * call without both document versions and the age attestation
     * (`RegisterRequest` validation). UI collects them before calling this.
     */
    suspend fun register(
        email: String,
        password: String,
        displayName: String?,
        acceptedTermsVersion: String,
        acceptedPrivacyVersion: String,
        ageAttested: Boolean,
    ): Result<SyncAuthResponse> =
        runCatching {
            val body = JSONObject()
                .put("email", email)
                .put("password", password)
                .put("acceptedTermsVersion", acceptedTermsVersion)
                .put("acceptedPrivacyVersion", acceptedPrivacyVersion)
                .put("ageAttested", ageAttested)
                .apply {
                    if (!displayName.isNullOrBlank()) put("displayName", displayName)
                }
                .toString()
            val resp = post("/api/v1/auth/register", body, requireAuth = false)
            val parsed = parseAuthResponse(resp)
            // Password-only account: no linked providers (spec §3.1). Any linked
            // providers are learned later via `fetchAccount()` on the next pass —
            // and a stale chip from an earlier session must not survive.
            auth.authProviders = emptyList()
            parsed
        }

    suspend fun login(email: String, password: String): Result<SyncAuthResponse> =
        runCatching {
            val body = JSONObject()
                .put("email", email)
                .put("password", password)
                .toString()
            val resp = post("/api/v1/auth/login", body, requireAuth = false)
            val parsed = parseAuthResponse(resp)
            auth.authProviders = emptyList()   // password path — no chip until /account says otherwise
            parsed
        }

    /**
     * OIDC sign-in with a provider-issued ID token (Google). The server verifies
     * the token against the provider's JWKS and creates the account on first use — the
     * consent fields matter only on that create path (same rule as `register`).
     * Mirror of iOS `SyncHTTPClient.oauth`.
     */
    suspend fun oauth(
        provider: String,
        idToken: String,
        email: String?,
        acceptedTermsVersion: String,
        acceptedPrivacyVersion: String,
        ageAttested: Boolean,
    ): Result<SyncAuthResponse> =
        runCatching {
            val body = JSONObject()
                .put("provider", provider)
                .put("idToken", idToken)
                .put("acceptedTermsVersion", acceptedTermsVersion)
                .put("acceptedPrivacyVersion", acceptedPrivacyVersion)
                .put("ageAttested", ageAttested)
                .apply {
                    if (!email.isNullOrBlank()) put("email", email)
                }
                .toString()
            val resp = post("/api/v1/auth/oauth", body, requireAuth = false)
            val parsed = parseAuthResponse(resp)
            // The provider that signed us in is known client-side — cache it so the
            // chip renders offline; `fetchAccount()` refreshes the full list later.
            auth.authProviders = listOf(provider)
            parsed
        }

    /**
     * Revokes the refresh token server-side, then clears local credentials.
     * Best-effort: a failed call still signs out locally.
     */
    suspend fun logout(): Result<Unit> = runCatching {
        auth.refreshToken?.let { rt ->
            val body = JSONObject().put("refreshToken", rt).toString()
            runCatching { post("/api/v1/auth/logout", body, requireAuth = false) }
        }
        auth.clear()
    }

    suspend fun forgotPassword(email: String): Result<Unit> =
        runCatching {
            val body = JSONObject().put("email", email).toString()
            post("/api/v1/auth/password/forgot", body, requireAuth = false)
            Unit
        }

    /** 6-digit code emailed at registration/resend. 204 on success; the server
     *  burns the code after a handful of wrong tries, so surface the error. */
    suspend fun verifyEmail(email: String, code: String): Result<Unit> =
        runCatching {
            val body = JSONObject()
                .put("email", email)
                .put("code", code)
                .toString()
            post("/api/v1/auth/email/verify", body, requireAuth = false)
            auth.emailVerified = true
            Unit
        }

    /** Always 204 by design (no account enumeration); the server rate-caps
     *  resends per account, so the UI just reports "sent". */
    suspend fun resendVerification(email: String): Result<Unit> =
        runCatching {
            val body = JSONObject().put("email", email).toString()
            post("/api/v1/auth/email/resend", body, requireAuth = false)
            Unit
        }

    suspend fun resetPassword(resetToken: String, newPassword: String): Result<Unit> =
        runCatching {
            val body = JSONObject()
                .put("resetToken", resetToken)
                .put("newPassword", newPassword)
                .toString()
            post("/api/v1/auth/password/reset", body, requireAuth = false)
            Unit
        }

    suspend fun changePassword(currentPassword: String, newPassword: String): Result<Unit> =
        runCatching {
            val body = JSONObject()
                .put("currentPassword", currentPassword)
                .put("newPassword", newPassword)
                .toString()
            post("/api/v1/auth/change-password", body, requireAuth = true)
            Unit
        }

    suspend fun refresh(): Result<SyncAuthResponse> = runCatching {
        val rt = auth.refreshToken ?: throw IllegalStateException("No refresh token")
        val body = JSONObject().put("refreshToken", rt).toString()
        val resp = post("/api/v1/auth/refresh", body, requireAuth = false)
        val parsed = parseAuthResponse(resp)
        auth.accessToken = parsed.accessToken
        auth.refreshToken = parsed.refreshToken
        parsed
    }

    suspend fun upload(request: SyncUploadRequest): Result<SyncUploadResponse> =
        runCatching {
            val resp = post("/api/v1/sync/upload", request.toJson().toString(), requireAuth = true)
            SyncUploadResponse.parse(JSONObject(resp))
        }

    suspend fun pull(table: String, since: Long, limit: Int = config.defaultPageSize): Result<SyncPullResponse> =
        runCatching {
            val path = "/api/v1/sync/pull?table=$table&since=$since&limit=$limit"
            val resp = get(path, requireAuth = true)
            SyncPullResponse.parse(JSONObject(resp))
        }

    /** Newest-first pull for restore passes: `before` is an inclusive
     *  server_updated_at bound; continue with `before = upTo` (the boundary
     *  second is re-sent and deduped — a batch can stamp 5000 rows into one
     *  second, so an exclusive bound could silently drop rows).
     *  Swift twin: `SyncHttpClient.pullDesc`. */
    suspend fun pullDesc(table: String, before: Long, limit: Int): Result<SyncPullResponse> =
        runCatching {
            val path = "/api/v1/sync/pull?table=$table&order=desc&before=$before&limit=$limit"
            val resp = get(path, requireAuth = true)
            SyncPullResponse.parse(JSONObject(resp))
        }

    suspend fun status(): Result<SyncStatusResponse> =
        runCatching {
            val resp = get("/api/v1/sync/status", requireAuth = true)
            SyncStatusResponse.parse(JSONObject(resp))
        }

    suspend fun deleteAccount(): Result<Unit> =
        runCatching {
            delete("/api/v1/account", requireAuth = true)
            auth.clear()
        }

    // == Unified profile + provider visibility (docs/proposals/unified-profile-sync.md §3) ==

    /** Account info + linked sign-in providers. Refreshes the cached provider
     *  list / email-verified flag on success. */
    suspend fun fetchAccount(): Result<SyncAccountInfo> =
        runCatching {
            val resp = get("/api/v1/account", requireAuth = true)
            SyncAccountInfo.parse(JSONObject(resp))
        }

    /** `GET /api/v1/profile` → the stored document, or null on 404 (never stored). */
    suspend fun fetchProfile(): Result<ProfileDocument?> =
        runCatching {
            try {
                ProfileDocument.parse(JSONObject(get("/api/v1/profile", requireAuth = true)))
            } catch (e: SyncHttpException) {
                if (e.code == 404) null else throw e
            }
        }

    /** `PUT /api/v1/profile` → the server's merged document. */
    suspend fun putProfile(document: ProfileDocument): Result<ProfileDocument> =
        runCatching {
            val resp = put("/api/v1/profile", document.toJson().toString(), requireAuth = true)
            ProfileDocument.parse(JSONObject(resp))
        }

    // == Server backup slot (spec 038) ==
    // Swift twin: `SyncHttpClient` backup methods (Strand/Sync/SyncHttpClient.swift).

    /** `GET /api/v1/backup/meta` → the slot metadata, or null on 404 (no slot). */
    suspend fun backupMeta(): Result<ServerBackupMeta?> =
        runCatching {
            try {
                ServerBackupMeta.parse(JSONObject(get("/api/v1/backup/meta", requireAuth = true)))
            } catch (e: SyncHttpException) {
                if (e.code == 404) null else throw e
            }
        }

    /** `PUT /api/v1/backup` — uploads the raw .movabak bytes; the server
     *  recomputes sha256 and 422s a body that doesn't match the header. */
    suspend fun putBackup(
        bytes: ByteArray,
        sha256: String,
        deviceLabel: String?,
        appVersion: String?,
    ): Result<ServerBackupMeta> =
        runCatching {
            val headers = buildMap {
                put("X-Mova-Backup-Sha256", sha256)
                if (!deviceLabel.isNullOrBlank()) put("X-Mova-Device-Label", deviceLabel)
                if (!appVersion.isNullOrBlank()) put("X-Mova-App-Version", appVersion)
            }
            val resp = execute(buildRequest(
                "/api/v1/backup", "PUT", bytes,
                requireAuth = true, mediaType = octetStream, extraHeaders = headers))
            ServerBackupMeta.parse(JSONObject(resp))
        }

    /** `GET /api/v1/backup` → raw .movabak bytes, null on 404 (no slot). */
    suspend fun downloadBackup(): Result<ByteArray?> =
        runCatching {
            try {
                executeBytes(buildRequest(
                    "/api/v1/backup", "GET", null,
                    requireAuth = true, mediaType = octetStream))
            } catch (e: SyncHttpException) {
                if (e.code == 404) null else throw e
            }
        }

    /** `DELETE /api/v1/backup` — idempotent slot removal. */
    suspend fun deleteBackup(): Result<Unit> =
        runCatching {
            delete("/api/v1/backup", requireAuth = true)
            Unit
        }

    // == Share links (spec 039) ==

    /** `POST /api/v1/shares` — mint a read-only link. The returned
     *  [CreatedShare] is the only place the plaintext token exists. */
    suspend fun createShare(label: String?, expiresInDays: Int?): Result<CreatedShare> =
        runCatching {
            val body = JSONObject().apply {
                if (!label.isNullOrBlank()) put("label", label.trim().take(80))
                if (expiresInDays != null) put("expiresInDays", expiresInDays)
            }
            CreatedShare.parse(JSONObject(
                post("/api/v1/shares", body.toString(), requireAuth = true)))
        }

    /** `GET /api/v1/shares` — the caller's links, metadata only. */
    suspend fun listShares(): Result<List<ShareLinkInfo>> =
        runCatching {
            val arr = org.json.JSONArray(get("/api/v1/shares", requireAuth = true))
            (0 until arr.length()).map { ShareLinkInfo.parse(arr.getJSONObject(it)) }
        }

    /** `DELETE /api/v1/shares/{id}` — revoke; 204 on success. */
    suspend fun revokeShare(id: String): Result<Unit> =
        runCatching {
            delete("/api/v1/shares/$id", requireAuth = true)
            Unit
        }

    // == End-to-end encryption channel (spec 010) ==
    // Swift twin: `SyncHttpClient` e2e methods (Strand/Sync/SyncHttpClient.swift).

    /** `PUT /api/v1/e2e/bundle` — opt-in / re-wrap. All fields are opaque to
     *  the server: salt + phrase-wrapped DEK + KDF params. */
    suspend fun putE2eBundle(
        salt: ByteArray,
        wrappedDek: ByteArray,
        iterations: Int,
        keyVersion: Int,
    ): Result<Unit> =
        runCatching {
            val body = JSONObject().apply {
                put("salt", Base64.getEncoder().encodeToString(salt))
                put("wrappedDek", Base64.getEncoder().encodeToString(wrappedDek))
                put("iterations", iterations)
                put("keyVersion", keyVersion)
            }
            put("/api/v1/e2e/bundle", body.toString(), requireAuth = true)
            Unit
        }

    /** `GET /api/v1/e2e/bundle` → null on the at-rest tier (404). Bundle
     *  presence is the account's E2E flag. */
    suspend fun e2eBundle(): Result<E2eBundle?> =
        runCatching {
            try {
                E2eBundle.parse(JSONObject(get("/api/v1/e2e/bundle", requireAuth = true)))
            } catch (e: SyncHttpException) {
                if (e.code == 404) null else throw e
            }
        }

    /** `DELETE /api/v1/e2e/bundle` — disables E2E and drops every ciphertext
     *  row server-side. Plaintext history is untouched. */
    suspend fun deleteE2eBundle(): Result<Unit> =
        runCatching {
            delete("/api/v1/e2e/bundle", requireAuth = true)
            Unit
        }

    /** `POST /api/v1/e2e/upload` — blind-key + ciphertext rows; upserts on
     *  (user, table, blind key) exactly like the plaintext mirrors. */
    suspend fun uploadE2e(table: String, rows: List<E2eRow>): Result<Int> =
        runCatching {
            val body = JSONObject().apply {
                put("table", table)
                put("rows", JSONArray().apply {
                    rows.forEach { r ->
                        put(JSONObject().apply { put("k", r.k); put("d", r.d) })
                    }
                })
            }
            JSONObject(post("/api/v1/e2e/upload", body.toString(), requireAuth = true))
                .getInt("inserted")
        }

    /** `GET /api/v1/e2e/pull` — identical paging contract to `/sync/pull`. */
    suspend fun pullE2e(table: String, since: Long, limit: Int = config.defaultPageSize): Result<E2ePullResponse> =
        runCatching {
            val resp = get("/api/v1/e2e/pull?table=$table&since=$since&limit=$limit", requireAuth = true)
            E2ePullResponse.parse(JSONObject(resp))
        }

    /** `order=desc&before=` — newest-first pages for restore hot windows. */
    suspend fun pullDescE2e(table: String, before: Long, limit: Int): Result<E2ePullResponse> =
        runCatching {
            val resp = get("/api/v1/e2e/pull?table=$table&order=desc&before=$before&limit=$limit",
                requireAuth = true)
            E2ePullResponse.parse(JSONObject(resp))
        }

    /** `GET /api/v1/e2e/status` — per-table ciphertext counts + stamps; same
     *  shape as `/sync/status` so the status surface covers both channels. */
    suspend fun e2eStatus(): Result<SyncStatusResponse> =
        runCatching {
            val resp = get("/api/v1/e2e/status", requireAuth = true)
            SyncStatusResponse.parse(JSONObject(resp))
        }

    // == Internal HTTP helpers ==

    private suspend fun post(path: String, body: String, requireAuth: Boolean): String =
        execute(buildRequest(path, "POST", body, requireAuth))

    private suspend fun put(path: String, body: String, requireAuth: Boolean): String =
        execute(buildRequest(path, "PUT", body, requireAuth))

    private suspend fun get(path: String, requireAuth: Boolean): String =
        execute(buildRequest(path, "GET", null, requireAuth))

    private suspend fun delete(path: String, requireAuth: Boolean): String =
        execute(buildRequest(path, "DELETE", null, requireAuth))

    private fun buildRequest(path: String, method: String, body: String?, requireAuth: Boolean): Request =
        buildRequest(path, method, body?.toByteArray(Charsets.UTF_8), requireAuth, json)

    private fun buildRequest(
        path: String,
        method: String,
        body: ByteArray?,
        requireAuth: Boolean,
        mediaType: MediaType,
        extraHeaders: Map<String, String> = emptyMap(),
    ): Request {
        val builder = Request.Builder()
            .url("${config.serverUrl}$path")
            .header(SyncProtocol.VERSION_HEADER, config.protocolVersion)
            .header("Accept", "application/json")
        if (requireAuth) {
            auth.accessToken?.let { builder.header("Authorization", "Bearer $it") }
        }
        extraHeaders.forEach { (name, value) -> builder.header(name, value) }
        when (method) {
            "GET" -> builder.get()
            "DELETE" -> builder.delete()
            "POST" -> builder.post(body!!.toRequestBody(mediaType))
            "PUT" -> builder.put(body!!.toRequestBody(mediaType))
        }
        return builder.build()
    }

    // == Pacing + retry ==
    //
    // Sync is a background job — it must never burst. Requests to the sync
    // endpoints are spaced so a long backlog drain stays under the server's
    // per-minute buckets on even a strict deploy (60 uploads/min, 30 pulls/min),
    // and a 429 / 5xx / dropped connection waits and retries in-place instead
    // of failing the table. What still fails stays dirty and the next worker
    // pass picks it up — the worker cadence IS the slow retry.
    // Swift twin: `SyncHttpClient.execute` (Strand/Sync/SyncHttpClient.swift).

    private val paceMutex = Mutex()

    /** Last send time per endpoint class — the mutex serializes reservations
     *  so parallel callers can't burst through the inter-request gap. */
    private val lastFiredAt = mutableMapOf<String, Long>()

    private fun paceKey(request: Request): String {
        val path = request.url.encodedPath
        return when {
            path.contains("/sync/pull") || path.contains("/e2e/pull") -> "pull"
            path.contains("/sync/upload") || path.contains("/e2e/upload") -> "upload"
            else -> "other"
        }
    }

    /** Deep passes (explicit restore / external power) pull faster — the
     *  server allows ~120 pulls/min; ~0.55s pacing stays under it while still
     *  honouring 429 back-off on stricter self-hosted deploys. */
    @Volatile private var fastPulls = false

    /** Called by the coordinator at pass start: `deep` → fast pull pacing. */
    fun setFastPulls(on: Boolean) { fastPulls = on }

    private fun paceIntervalMs(key: String): Long = when (key) {
        "pull" -> if (fastPulls) 550L else 2_050L  // ~109/min deep / ~29/min sustained
        "upload" -> 1_050L  // ~57/min sustained
        else -> 250L
    }

    private suspend fun pace(request: Request) {
        val key = paceKey(request)
        paceMutex.withLock {
            val last = lastFiredAt[key]
            if (last != null) {
                val wait = paceIntervalMs(key) - (SystemClock.elapsedRealtime() - last)
                if (wait > 0) delay(wait)
            }
            lastFiredAt[key] = SystemClock.elapsedRealtime()
        }
    }

    /** Wait time before a retry. Honors `Retry-After` when the server sends
     *  one; otherwise a modest ramp — the rate bucket refills continuously,
     *  so a short wait usually clears a 429. */
    private fun retryDelayMs(statusCode: Int?, attempt: Int, response: Response?): Long {
        response?.header("Retry-After")?.toLongOrNull()?.let { return it * 1_000 }
        return when (statusCode) {
            429 -> if (attempt == 1) 10_000L else 30_000L
            else -> if (attempt == 1) 4_000L else 12_000L // network drop / 5xx
        }
    }

    private suspend fun execute(request: Request): String =
        String(executeBytes(request), Charsets.UTF_8)

    private suspend fun executeBytes(request: Request): ByteArray {
        for (attempt in 1..MAX_ATTEMPTS) {
            pace(request)
            var response = try {
                client.newCall(request).await()
            } catch (e: IOException) {
                // Transient network failure — back off and retry in-place.
                if (attempt < MAX_ATTEMPTS) {
                    delay(retryDelayMs(null, attempt, null))
                    continue
                }
                throw e
            }
            // 401 → single refresh, then retry once. A second 401 clears tokens.
            if (response.code == 401 && request.header("Authorization") != null) {
                response.close()
                val refreshResult = refresh()
                val refreshed = refreshResult.getOrNull()
                if (refreshed != null) {
                    val retry = request.newBuilder()
                        .header("Authorization", "Bearer ${refreshed.accessToken}")
                        .build()
                    response = client.newCall(retry).await()
                    if (response.code == 401) {
                        response.close()
                        auth.clear() // force re-authentication
                        throw IOException("Authentication failed after refresh")
                    }
                } else {
                    // Only a DEFINITIVE rejection clears the session: the refresh
                    // endpoint answered 401. A transport drop, a 5xx or a 429 is
                    // transient — clearing credentials on it signs the user out
                    // for a server wobble (Swift twin: SyncHttpClient.execute).
                    val failure = refreshResult.exceptionOrNull()
                    if (failure is SyncHttpException && failure.code == 401) {
                        auth.clear()
                        throw IOException("Token refresh rejected")
                    }
                    throw failure ?: IOException("Token refresh failed")
                }
            }
            // Rate-limited or server-erroring → wait and retry in-place.
            if ((response.code == 429 || response.code >= 500) && attempt < MAX_ATTEMPTS) {
                val wait = retryDelayMs(response.code, attempt, response)
                response.close()
                delay(wait)
                continue
            }
            try {
                if (response.code !in 200..299) {
                    throw SyncHttpException(response.code, errorMessage(response.body?.string()))
                }
                return response.body?.bytes() ?: ByteArray(0)
            } finally {
                response.close()
            }
        }
        throw IOException("Sync request failed after $MAX_ATTEMPTS attempts") // unreachable
    }

    /** Extracts the server's `{"error": "..."}` / `{"message": "..."}` body so
     * callers can show the real reason ("Email already registered"). */
    private fun errorMessage(body: String?): String? {
        if (body.isNullOrBlank()) return null
        return runCatching {
            val json = JSONObject(body)
            json.optString("error").ifBlank { json.optString("message") }.ifBlank { null }
        }.getOrNull()
    }

    private fun parseAuthResponse(body: String): SyncAuthResponse {
        val json = JSONObject(body)
        return SyncAuthResponse(
            accessToken = json.getString("accessToken"),
            refreshToken = json.getString("refreshToken"),
            userId = json.optString("userId").ifBlank { null },
            email = json.optString("email").ifBlank { null },
            displayName = json.optString("displayName").ifBlank { null },
            emailVerified = json.optBoolean("emailVerified", false),
        ).also {
            auth.accessToken = it.accessToken
            auth.refreshToken = it.refreshToken
            auth.emailVerified = it.emailVerified
            // `isConfigured` needs a resolvable URL beside the tokens — persist the
            // endpoint that produced them ("saved for real on sign-in").
            auth.serverUrl = config.serverUrl
            it.email?.let { e -> auth.userEmail = e }
            it.userId?.let { id -> auth.userId = id }
            it.displayName?.let { n -> auth.displayName = n }
        }
    }

    companion object {
        /** Attempts per request (initial + retries) before surfacing an error. */
        private const val MAX_ATTEMPTS = 3

        internal fun defaultClient(timeoutSeconds: Long): OkHttpClient = OkHttpClient.Builder()
            .followRedirects(false)
            .followSslRedirects(false)
            .connectTimeout(timeoutSeconds, TimeUnit.SECONDS)
            .readTimeout(timeoutSeconds, TimeUnit.SECONDS)
            .writeTimeout(timeoutSeconds, TimeUnit.SECONDS)
            .build()

        private suspend fun Call.await(): Response = suspendCancellableCoroutine { cont ->
            cont.invokeOnCancellation { cancel() }
            enqueue(object : Callback {
                override fun onFailure(call: Call, e: IOException) {
                    if (cont.isActive) cont.resumeWithException(e)
                }
                override fun onResponse(call: Call, response: Response) {
                    if (cont.isActive) cont.resume(response) { response.close() }
                    else response.close()
                }
            })
        }
    }
}

/**
 * A non-2xx HTTP response from the sync API. Carries the status [code] so callers
 * can branch on it (e.g. `fetchProfile` treats 404 as "no remote document").
 * The message keeps the legacy `"HTTP <code>: <server message>"` shape that
 * `HostedSyncController.friendly` parses.
 */
class SyncHttpException(val code: Int, message: String?) :
    IOException("HTTP $code: $message")

private fun JSONObject.put(key: String, value: Any?): JSONObject {
    when (value) {
        null -> put(key, null as Any?)
        is String -> put(key, value)
        is Int -> put(key, value)
        is Long -> put(key, value)
        is Boolean -> put(key, value)
        is Double -> put(key, value)
        is JSONObject -> put(key, value)
        is JSONArray -> put(key, value)
        else -> put(key, value.toString())
    }
    return this
}
