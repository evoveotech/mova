package com.mova.sync

import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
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

    suspend fun register(email: String, password: String): Result<SyncAuthResponse> =
        runCatching {
            val body = JSONObject()
                .put("email", email)
                .put("password", password)
                .toString()
            val resp = post("/api/v1/auth/register", body, requireAuth = false)
            parseAuthResponse(resp)
        }

    suspend fun login(email: String, password: String): Result<SyncAuthResponse> =
        runCatching {
            val body = JSONObject()
                .put("email", email)
                .put("password", password)
                .toString()
            val resp = post("/api/v1/auth/login", body, requireAuth = false)
            parseAuthResponse(resp)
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

    // == Internal HTTP helpers ==

    private suspend fun post(path: String, body: String, requireAuth: Boolean): String =
        execute(buildRequest(path, "POST", body, requireAuth))

    private suspend fun get(path: String, requireAuth: Boolean): String =
        execute(buildRequest(path, "GET", null, requireAuth))

    private suspend fun delete(path: String, requireAuth: Boolean): String =
        execute(buildRequest(path, "DELETE", null, requireAuth))

    private fun buildRequest(path: String, method: String, body: String?, requireAuth: Boolean): Request {
        val builder = Request.Builder()
            .url("${config.serverUrl}$path")
            .header(SyncProtocol.VERSION_HEADER, config.protocolVersion)
            .header("Accept", "application/json")
        if (requireAuth) {
            auth.accessToken?.let { builder.header("Authorization", "Bearer $it") }
        }
        when (method) {
            "GET" -> builder.get()
            "DELETE" -> builder.delete()
            "POST" -> builder.post(body!!.toRequestBody(json))
        }
        return builder.build()
    }

    private suspend fun execute(request: Request): String {
        var response = client.newCall(request).await()
        // 401 → single refresh, then retry once. A second 401 clears tokens.
        if (response.code == 401 && request.header("Authorization") != null) {
            response.close()
            val refreshed = refresh().getOrNull()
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
                auth.clear()
                throw IOException("Token refresh failed")
            }
        }
        try {
            if (response.code !in 200..299) {
                throw IOException("HTTP ${response.code}: ${response.body?.string()?.take(500)}")
            }
            return response.body?.string() ?: ""
        } finally {
            response.close()
        }
    }

    private fun parseAuthResponse(body: String): SyncAuthResponse {
        val json = JSONObject(body)
        return SyncAuthResponse(
            accessToken = json.getString("accessToken"),
            refreshToken = json.getString("refreshToken"),
        ).also {
            auth.accessToken = it.accessToken
            auth.refreshToken = it.refreshToken
        }
    }

    companion object {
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
