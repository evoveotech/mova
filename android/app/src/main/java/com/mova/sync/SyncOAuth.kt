package com.mova.sync

import android.content.Context
import android.net.Uri
import androidx.browser.customtabs.CustomTabsIntent
import com.mova.BuildConfig
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import java.util.UUID
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject

/**
 * Client-side pieces of the hosted-sync OAuth sign-in ("Continue with Google").
 * The flow yields the provider's OIDC ID token, which the app then sends to
 * `POST /api/v1/auth/oauth` — the server verifies it against the provider's
 * JWKS (`OAuthTokenVerifier`) and links or creates the account.
 *
 * Mirror of iOS `Strand/Sync/SyncOAuth.swift`. The Google lane uses the same
 * OIDC code flow + PKCE as the iOS `ASWebAuthenticationSession` path, driven
 * through a Chrome Custom Tab; the redirect is Google's conventional
 * `com.googleusercontent.apps.<id>:/oauth2callback` captured by
 * [OAuthRedirectActivity]'s manifest intent filter. The client ID it sends is
 * the same one the server trusts (`mova.oauth.google-client-id`), so the token
 * audience verifies with no server-side change. (Credential Manager would also
 * work, but its ID token carries the WEB client id as `aud` — supporting it
 * needs the verifier to accept a second audience, which is a server change.)
 *
 * Apple sign-in is intentionally absent: `ASAuthorizationController` is an
 * Apple-platform API, and Apple's web flow is out of scope — the Android OAuth
 * lane is Google only.
 *
 * Nothing here runs unless the user taps the provider button — offline mode
 * never touches this code path (local-first, docs/SCOPE.md).
 */

/** The result of a finished provider flow — the ID token plus whatever profile
 *  the provider returned. `email` is forwarded to the server for the
 *  account-create path. */
data class SyncOAuthCredential(
    val provider: String, // "google" — matches OAuthLoginRequest.provider
    val idToken: String,
    val email: String?,
    val displayName: String?,
)

sealed class SyncOAuthError(message: String) : Exception(message) {
    /** The build's Google client ID isn't set — the button surfaces this as a
     *  hint rather than pretending to work. */
    data object GoogleNotConfigured :
        SyncOAuthError("Google sign-in isn't configured in this build yet.")

    /** The user dismissed the Custom Tab or left the flow — silent, not a
     *  user-facing error. */
    data object Cancelled : SyncOAuthError("Sign-in was cancelled.")

    class Failed(message: String) : SyncOAuthError(message)
}

/**
 * OAuth configuration — read from [BuildConfig] fields baked by
 * `MOVA_GOOGLE_CLIENT_ID` (gradle property / env) so a signed build carries its
 * own ID (client IDs are public identifiers, not secrets — they still don't
 * get hard-coded here because a build without them must simply report "not
 * configured"). Mirror of iOS `SyncOAuthConfig`.
 */
object SyncOAuthConfig {
    /** Google OAuth client ID (`….apps.googleusercontent.com`), the SAME id the
     *  server checks as the token audience (`mova.oauth.google-client-id`). */
    val googleClientId: String get() = BuildConfig.MOVA_GOOGLE_CLIENT_ID

    val googleConfigured: Boolean get() = googleClientId.isNotEmpty()
}

/**
 * Google's OIDC code flow over a Custom Tab with PKCE — the same consent UX as
 * the Google Sign-In SDK, without the dependency. The tab hands the
 * `com.googleusercontent.apps.<id>:/oauth2callback` redirect to
 * [OAuthRedirectActivity], which resolves the pending [CompletableDeferred];
 * if the user backs out of the tab instead, the hosting composable calls
 * [onHostResumed] on its next ON_RESUME to fail the attempt as cancelled.
 */
object GoogleSignInCoordinator {

    private val http = OkHttpClient()
    private val secureRandom = SecureRandom()

    /** The in-flight consent flow — resolved by [deliver], failed by
     *  [onHostResumed]. At most one runs at a time. */
    private var pending: CompletableDeferred<Uri>? = null

    suspend fun signIn(context: Context): SyncOAuthCredential {
        val clientId = SyncOAuthConfig.googleClientId
        if (clientId.isEmpty()) throw SyncOAuthError.GoogleNotConfigured
        if (pending != null) throw SyncOAuthError.Failed("A sign-in is already in progress.")

        val redirectUri = redirectUriFor(clientId)
        val verifier = codeVerifier()
        val state = UUID.randomUUID().toString()
        val nonce = UUID.randomUUID().toString()
        val authUrl = buildAuthUrl(
            clientId = clientId,
            redirectUri = redirectUri,
            state = state,
            nonce = nonce,
            codeChallenge = codeChallenge(verifier),
        )

        val deferred = CompletableDeferred<Uri>()
        pending = deferred
        try {
            CustomTabsIntent.Builder().build().launchUrl(context, Uri.parse(authUrl))
        } catch (e: Exception) {
            pending = null
            throw SyncOAuthError.Failed("Couldn't open the Google sign-in page.")
        }

        val callback = try {
            deferred.await()
        } finally {
            pending = null
        }

        val query = callback.queryParameterNames
            .associateWith { callback.getQueryParameter(it) ?: "" }
        if (query["state"] != state) throw SyncOAuthError.Failed("Sign-in state mismatch.")
        val code = query["code"]
        if (code.isNullOrEmpty()) {
            throw SyncOAuthError.Failed(query["error"]?.let { "Google: $it" } ?: "Google returned no code.")
        }

        val idToken = exchange(code, verifier, clientId, redirectUri)
        val claims = jwtClaims(idToken)
        if (claims.optString("nonce") != nonce) {
            throw SyncOAuthError.Failed("Sign-in nonce mismatch.")
        }
        return SyncOAuthCredential(
            provider = "google",
            idToken = idToken,
            email = claims.optString("email").ifBlank { null },
            displayName = claims.optString("name").ifBlank { null },
        )
    }

    /** Called by [OAuthRedirectActivity] with the intercepted redirect URI. */
    fun deliver(uri: Uri?): Boolean {
        val p = pending ?: return false
        return if (uri != null) p.complete(uri) else {
            p.completeExceptionally(SyncOAuthError.Failed("Google returned no redirect."))
            true
        }
    }

    /**
     * Custom Tabs report no cancel signal, so the host cancels the dangling
     * attempt when it resumes without a delivered redirect (the user closed the
     * tab). On the success path [OAuthRedirectActivity] delivers the URI before
     * the host's ON_RESUME lands, so this can only fire on a genuine abort.
     */
    fun onHostResumed() {
        pending?.let {
            pending = null
            it.completeExceptionally(SyncOAuthError.Cancelled)
        }
    }

    // MARK: - URL / token pieces (pure — unit-tested)

    /** `client_id` `123-abc.apps.googleusercontent.com` → redirect
     *  `com.googleusercontent.apps.123-abc:/oauth2callback` — the reversed
     *  custom scheme Google registers for native apps (same as iOS). */
    internal fun redirectUriFor(clientId: String): String {
        val shortId = clientId.removeSuffix(".apps.googleusercontent.com")
        return "com.googleusercontent.apps.$shortId:/oauth2callback"
    }

    internal fun buildAuthUrl(
        clientId: String,
        redirectUri: String,
        state: String,
        nonce: String,
        codeChallenge: String,
    ): String = Uri.parse("https://accounts.google.com/o/oauth2/v2/auth").buildUpon()
        .appendQueryParameter("client_id", clientId)
        .appendQueryParameter("redirect_uri", redirectUri)
        .appendQueryParameter("response_type", "code")
        .appendQueryParameter("scope", "openid email profile")
        .appendQueryParameter("state", state)
        .appendQueryParameter("nonce", nonce)
        .appendQueryParameter("code_challenge", codeChallenge)
        .appendQueryParameter("code_challenge_method", "S256")
        .build()
        .toString()

    /** Authorization-code → tokens exchange at Google's token endpoint. OAuth
     *  clients are public clients — PKCE stands in for a secret. */
    private suspend fun exchange(
        code: String,
        verifier: String,
        clientId: String,
        redirectUri: String,
    ): String = withContext(Dispatchers.IO) {
        val body = listOf(
            "code" to code,
            "client_id" to clientId,
            "redirect_uri" to redirectUri,
            "grant_type" to "authorization_code",
            "code_verifier" to verifier,
        ).joinToString("&") { (k, v) -> "$k=${Uri.encode(v)}" }
            .toRequestBody("application/x-www-form-urlencoded".toMediaType())
        val request = Request.Builder()
            .url("https://oauth2.googleapis.com/token")
            .post(body)
            .build()
        http.newCall(request).execute().use { resp ->
            val json = resp.body?.string()?.let { runCatching { JSONObject(it) }.getOrNull() }
            val token = json?.optString("id_token")?.takeIf { it.isNotEmpty() }
            if (!resp.isSuccessful || token == null) {
                throw SyncOAuthError.Failed("Google token exchange failed.")
            }
            token
        }
    }

    // MARK: - PKCE + JWT helpers

    internal fun codeVerifier(): String {
        val bytes = ByteArray(32)
        secureRandom.nextBytes(bytes)
        return base64url(bytes)
    }

    internal fun codeChallenge(verifier: String): String =
        base64url(MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray(Charsets.UTF_8)))

    internal fun base64url(data: ByteArray): String =
        Base64.getUrlEncoder().withoutPadding().encodeToString(data)

    /** Decode the unverified claims segment of a JWT — used only for
     *  nonce/email extraction; the server does the real signature + issuer +
     *  audience verification. */
    internal fun jwtClaims(jwt: String): JSONObject {
        val parts = jwt.split(".")
        if (parts.size < 2) return JSONObject()
        return runCatching {
            JSONObject(String(Base64.getUrlDecoder().decode(parts[1]), Charsets.UTF_8))
        }.getOrDefault(JSONObject())
    }
}

