package com.mova.sync

import android.content.Context
import android.content.SharedPreferences
import com.mova.data.WhoopDatabase
import com.mova.ui.ProfileStore
import kotlinx.coroutines.runBlocking
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

/**
 * Spec 022 FR-05 — session binding for `ProfileSync.syncOnce`, mirroring the
 * Swift `HostedProfileSync.syncNow` guards: the account id is captured before
 * the GET and re-checked before every local apply / PUT. A sign-out or account
 * switch mid-cycle must stop the merge from writing into (or under) a session
 * that no longer exists. Driven through an injected OkHttp interceptor so the
 * session can be flipped mid-flight with no real server.
 */
@RunWith(RobolectricTestRunner::class)
class ProfileSyncSessionTest {

    private val ctx: Context get() = RuntimeEnvironment.getApplication()

    private fun configuredAuth(): SyncAuthManager = SyncAuthManager(ctx).apply {
        clear()
        serverUrl = "https://test.mova.app"
        accessToken = "token"
        userId = "user-a"
    }

    private fun docJson(fields: String, ts: String): String =
        """{"fields":{$fields},"fieldTimestamps":{$ts},"updatedAt":999}"""

    /** OkHttp client whose every request is answered by [handler] — no network. */
    private fun client(
        auth: SyncAuthManager,
        handler: (Request) -> Pair<Int, String>,
    ): SyncHttpClient {
        val http = OkHttpClient.Builder().addInterceptor(Interceptor { chain ->
            val (code, body) = handler(chain.request())
            Response.Builder()
                .request(chain.request())
                .protocol(Protocol.HTTP_1_1)
                .code(code)
                .message("test")
                .body(body.toResponseBody("application/json".toMediaType()))
                .build()
        }).build()
        return SyncHttpClient(auth, SyncConfig(serverUrl = "https://test.mova.app"), http)
    }

    private fun requestBody(request: Request): String {
        val buf = Buffer()
        request.body!!.writeTo(buf)
        return buf.readUtf8()
    }

    @Test
    fun `unconfirmed tier stops before data sync`() = runBlocking {
        val paths = mutableListOf<String>()
        val http = client(configuredAuth()) { request ->
            paths.add(request.url.encodedPath)
            200 to "{}"
        }
        val cursors = SyncCursorStore(ctx)
        val local = RoomSyncLocalDataSource(WhoopDatabase.get(ctx).openHelper.writableDatabase, cursors)
        val result = SyncCoordinator(http, cursors, local).syncOnce(deep = false)
        assertEquals(listOf("e2e:tier-unconfirmed"), result.errors)
        assertEquals(listOf("/api/v1/e2e/bundle"), paths)
    }

    @Test
    fun `merges and returns the stored doc when the session is stable`() = runBlocking {
        val auth = configuredAuth()
        var puts = 0
        val http = client(auth) { req ->
            when {
                req.url.encodedPath == "/api/v1/profile" && req.method == "GET" ->
                    200 to docJson("\"weightKg\":99.0", "\"weightKg\":200")
                req.url.encodedPath == "/api/v1/profile" && req.method == "PUT" -> {
                    puts++
                    200 to requestBody(req)   // server echoes the merged doc
                }
                else -> 404 to "{}"
            }
        }
        val store = ProfileStore(FakePrefs())
        val resolved = ProfileSync.syncOnce(http, store, auth)
        assertEquals(99.0, resolved?.fields?.weightKg)
        assertEquals(99.0, store.weightKg, 0.0)          // remote winner applied
        assertEquals(200L, store.fieldTimestamps["weightKg"])
        assertEquals(1, puts)
    }

    @Test
    fun `aborts the apply and the PUT when the account changes during the GET`() = runBlocking {
        val auth = configuredAuth()
        var puts = 0
        val http = client(auth) { req ->
            when {
                req.url.encodedPath == "/api/v1/profile" && req.method == "GET" -> {
                    auth.userId = "user-b"               // signed into another account mid-flight
                    200 to docJson("\"weightKg\":99.0", "\"weightKg\":999")
                }
                req.url.encodedPath == "/api/v1/profile" && req.method == "PUT" -> {
                    puts++
                    200 to requestBody(req)
                }
                else -> 404 to "{}"
            }
        }
        val store = ProfileStore(FakePrefs())
        assertNull(ProfileSync.syncOnce(http, store, auth))
        assertEquals(0, puts)                            // never pushed under a dead session
        assertNotEquals(99.0, store.weightKg, 0.0)       // remote winner never applied
    }

    @Test
    fun `aborts the final apply when the session is cleared during the PUT`() = runBlocking {
        val auth = configuredAuth()
        var puts = 0
        val http = client(auth) { req ->
            when {
                req.url.encodedPath == "/api/v1/profile" && req.method == "GET" ->
                    200 to docJson("\"weightKg\":99.0", "\"weightKg\":999")
                req.url.encodedPath == "/api/v1/profile" && req.method == "PUT" -> {
                    puts++
                    auth.clear()                          // signed out while the PUT was in flight
                    // The server already stored a doc carrying ANOTHER account-visible
                    // field (sex=female): without the post-PUT guard this gets applied.
                    200 to docJson(
                        "\"weightKg\":99.0,\"sex\":\"female\"",
                        "\"weightKg\":999,\"sex\":500",
                    )
                }
                else -> 404 to "{}"
            }
        }
        val store = ProfileStore(FakePrefs())
        assertNull(ProfileSync.syncOnce(http, store, auth))
        assertEquals(1, puts)                            // the PUT itself had already left
        assertEquals(99.0, store.weightKg, 0.0)          // pre-PUT merge applied
        assertNotEquals("female", store.sex)             // post-PUT merge skipped
    }

    /** Same in-memory SharedPreferences fake the other ProfileStore tests use. */
    private class FakePrefs : SharedPreferences {
        private val map = HashMap<String, Any?>()
        override fun getInt(key: String, defValue: Int): Int = map[key] as? Int ?: defValue
        override fun getLong(key: String, defValue: Long): Long = map[key] as? Long ?: defValue
        override fun getFloat(key: String, defValue: Float): Float = map[key] as? Float ?: defValue
        override fun getBoolean(key: String, defValue: Boolean): Boolean = map[key] as? Boolean ?: defValue
        override fun getString(key: String, defValue: String?): String? = map[key] as? String ?: defValue
        @Suppress("UNCHECKED_CAST")
        override fun getStringSet(key: String, defValues: MutableSet<String>?): MutableSet<String>? =
            map[key] as? MutableSet<String> ?: defValues
        override fun getAll(): MutableMap<String, *> = HashMap(map)
        override fun contains(key: String): Boolean = map.containsKey(key)
        override fun registerOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener?) {}
        override fun unregisterOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener?) {}
        override fun edit(): SharedPreferences.Editor = FakeEditor()
        private inner class FakeEditor : SharedPreferences.Editor {
            private val pending = HashMap<String, Any?>()
            private val removed = HashSet<String>()
            override fun putString(key: String, value: String?): SharedPreferences.Editor { pending[key] = value; return this }
            override fun putStringSet(key: String, values: MutableSet<String>?): SharedPreferences.Editor { pending[key] = values; return this }
            override fun putInt(key: String, value: Int): SharedPreferences.Editor { pending[key] = value; return this }
            override fun putLong(key: String, value: Long): SharedPreferences.Editor { pending[key] = value; return this }
            override fun putFloat(key: String, value: Float): SharedPreferences.Editor { pending[key] = value; return this }
            override fun putBoolean(key: String, value: Boolean): SharedPreferences.Editor { pending[key] = value; return this }
            override fun remove(key: String): SharedPreferences.Editor { removed.add(key); return this }
            override fun clear(): SharedPreferences.Editor { map.clear(); return this }
            override fun commit(): Boolean { flush(); return true }
            override fun apply() { flush() }
            private fun flush() {
                for (k in removed) map.remove(k)
                map.putAll(pending)
                removed.clear()
                pending.clear()
            }
        }
    }
}
