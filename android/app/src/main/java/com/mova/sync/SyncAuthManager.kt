package com.mova.sync

import android.content.Context
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import com.mova.BuildConfig

/**
 * Stores the opt-in hosted sync credentials (server URL, access token, refresh
 * token) in EncryptedSharedPreferences. Tokens are never logged and never
 * written to plain SharedPreferences.
 *
 * If no server URL is configured, sync is dormant — the local store remains
 * authoritative and the BLE strap path is unaffected (local-first).
 */
class SyncAuthManager(context: Context) {

    private val prefs = EncryptedSharedPreferences.create(
        context,
        "mova_sync_auth",
        MasterKey.Builder(context).setKeyScheme(MasterKey.KeyScheme.AES256_GCM).build(),
        EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
        EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
    )

    // Resolution order mirrors iOS `SyncAuthManager.serverURL`: the build-baked
    // `MOVA_DEFAULT_SYNC_URL` (operator-managed) wins — the stored value is the
    // fallback for builds shipped without a baked URL (self-hosters).
    var serverUrl: String?
        get() = BuildConfig.MOVA_DEFAULT_SYNC_URL.takeIf { it.isNotBlank() }
            ?: prefs.getString(KEY_SERVER_URL, null)
        set(value) = prefs.edit().putString(KEY_SERVER_URL, value).apply()

    var accessToken: String?
        get() = prefs.getString(KEY_ACCESS_TOKEN, null)
        set(value) = prefs.edit().putString(KEY_ACCESS_TOKEN, value).apply()

    var refreshToken: String?
        get() = prefs.getString(KEY_REFRESH_TOKEN, null)
        set(value) = prefs.edit().putString(KEY_REFRESH_TOKEN, value).apply()

    var userEmail: String?
        get() = prefs.getString(KEY_USER_EMAIL, null)
        set(value) = prefs.edit().putString(KEY_USER_EMAIL, value).apply()

    var userId: String?
        get() = prefs.getString(KEY_USER_ID, null)
        set(value) = prefs.edit().putString(KEY_USER_ID, value).apply()

    var displayName: String?
        get() = prefs.getString(KEY_DISPLAY_NAME, null)
        set(value) = prefs.edit().putString(KEY_DISPLAY_NAME, value).apply()

    /** Mailbox control proven on the server (code/link/OAuth). Persisted so the
     *  verify prompt survives process death. */
    var emailVerified: Boolean
        get() = prefs.getBoolean(KEY_EMAIL_VERIFIED, false)
        set(value) = prefs.edit().putBoolean(KEY_EMAIL_VERIFIED, value).apply()

    /**
     * The sign-in providers linked to this account — `"google"` / `"apple"`,
     * comma-joined under `auth_providers` (unified-profile spec §3.1). Persisted
     * beside the tokens so the provider chip renders offline; empty for a
     * password-only account. Written at sign-in (empty on email auth, the used
     * provider on OAuth) and refreshed from `GET /api/v1/account` when reachable.
     */
    var authProviders: List<String>
        get() = prefs.getString(KEY_AUTH_PROVIDERS, null)
            ?.split(",")?.map { it.trim() }?.filter { it.isNotEmpty() } ?: emptyList()
        set(value) = prefs.edit().apply {
            // Empty DELETES the key — same shape as the Swift twin's provider cache.
            if (value.isEmpty()) remove(KEY_AUTH_PROVIDERS)
            else putString(KEY_AUTH_PROVIDERS, value.joinToString(","))
        }.apply()

    /** Spec 010 — the E2E data key (base64), written at opt-in or after a
     *  successful recovery-phrase unlock. Same store as the tokens —
     *  EncryptedSharedPreferences. Losing it just means the phrase prompt
     *  re-appears; it is not itself the recovery material. */
    var e2eDek: ByteArray?
        get() = prefs.getString(KEY_E2E_DEK, null)
            ?.let { runCatching { java.util.Base64.getDecoder().decode(it) }.getOrNull() }
        set(value) = prefs.edit().apply {
            if (value == null) remove(KEY_E2E_DEK)
            else putString(KEY_E2E_DEK, java.util.Base64.getEncoder().encodeToString(value))
        }.apply()

    /** True when the user has opted in and configured a server URL + tokens. */
    val isConfigured: Boolean
        get() = !serverUrl.isNullOrBlank() && !accessToken.isNullOrBlank()

    /** Clears all credentials (called on logout or account deletion). */
    fun clear() {
        prefs.edit().clear().apply()
    }

    companion object {
        private const val KEY_SERVER_URL = "server_url"
        private const val KEY_ACCESS_TOKEN = "access_token"
        private const val KEY_REFRESH_TOKEN = "refresh_token"
        private const val KEY_USER_EMAIL = "user_email"
        private const val KEY_USER_ID = "user_id"
        private const val KEY_DISPLAY_NAME = "display_name"
        private const val KEY_EMAIL_VERIFIED = "email_verified"
        private const val KEY_AUTH_PROVIDERS = "auth_providers"
        private const val KEY_E2E_DEK = "e2e_dek"
    }
}
