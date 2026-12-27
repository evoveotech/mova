package com.mova.sync

import android.content.Context
import android.net.Uri
import java.security.MessageDigest
import java.util.Base64
import kotlinx.coroutines.runBlocking
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

/**
 * Android twin of the iOS `GoogleSignInCoordinator` pieces that must not drift:
 * the auth-URL contract (client id, reversed-scheme redirect, PKCE S256, state +
 * nonce), the unverified-claims decode, and `SyncHttpClient.oauth`'s request
 * body + provider-chip write (`POST /api/v1/auth/oauth`, spec §3.1).
 *
 * The Custom Tab itself, the redirect Activity, and the real Google round-trip
 * are device-only — same coverage boundary as the Swift side.
 */
@RunWith(RobolectricTestRunner::class)
class SyncOAuthTest {

    private val ctx: Context get() = RuntimeEnvironment.getApplication()

    // MARK: - URL building

    @Test
    fun `redirect uri is the reversed client-id scheme`() {
        assertEquals(
            "com.googleusercontent.apps.123-abc:/oauth2callback",
            GoogleSignInCoordinator.redirectUriFor("123-abc.apps.googleusercontent.com"),
        )
    }

    @Test
    fun `auth url carries the oidc code-flow parameters`() {
        val url = GoogleSignInCoordinator.buildAuthUrl(
            clientId = "123-abc.apps.googleusercontent.com",
            redirectUri = "com.googleusercontent.apps.123-abc:/oauth2callback",
            state = "state-1",
            nonce = "nonce-1",
            codeChallenge = "challenge-1",
        )
        val uri = Uri.parse(url)
        assertEquals("accounts.google.com", uri.host)
        assertEquals("/o/oauth2/v2/auth", uri.path)
        assertEquals("123-abc.apps.googleusercontent.com", uri.getQueryParameter("client_id"))
        assertEquals("com.googleusercontent.apps.123-abc:/oauth2callback", uri.getQueryParameter("redirect_uri"))
        assertEquals("code", uri.getQueryParameter("response_type"))
        assertEquals("openid email profile", uri.getQueryParameter("scope"))
        assertEquals("state-1", uri.getQueryParameter("state"))
        assertEquals("nonce-1", uri.getQueryParameter("nonce"))
        assertEquals("challenge-1", uri.getQueryParameter("code_challenge"))
        assertEquals("S256", uri.getQueryParameter("code_challenge_method"))
    }

    // MARK: - PKCE

    @Test
    fun `code challenge is the s256 base64url of the verifier`() {
        val verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        val expected = Base64.getUrlEncoder().withoutPadding().encodeToString(
            MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray()),
        )
        assertEquals(expected, GoogleSignInCoordinator.codeChallenge(verifier))
    }

    @Test
    fun `verifier is 43 url-safe chars`() {
        val verifier = GoogleSignInCoordinator.codeVerifier()
        assertEquals(43, verifier.length)
        assertTrue(verifier.matches(Regex("[A-Za-z0-9_-]+")))
    }

    // MARK: - JWT claims

    private fun jwt(payload: String): String {
        val enc = { s: String -> Base64.getUrlEncoder().withoutPadding().encodeToString(s.toByteArray()) }
        return "${enc("""{"alg":"RS256","kid":"k"}""")}.${enc(payload)}.sig"
    }

    @Test
    fun `jwtClaims decodes the payload segment`() {
        val claims = GoogleSignInCoordinator.jwtClaims(jwt("""{"sub":"u1","email":"a@b.c","nonce":"n"}"""))
        assertEquals("u1", claims.getString("sub"))
        assertEquals("a@b.c", claims.getString("email"))
        assertEquals("n", claims.getString("nonce"))
    }

    @Test
    fun `jwtClaims survives a missing padding`() {
        // A payload whose base64url length isn't a multiple of 4 must still decode.
        val claims = GoogleSignInCoordinator.jwtClaims(jwt("""{"e":"x"}"""))
        assertEquals("x", claims.getString("e"))
    }

    @Test
    fun `jwtClaims returns empty on malformed input`() {
        assertEquals(0, GoogleSignInCoordinator.jwtClaims("not-a-jwt").length())
        assertEquals(0, GoogleSignInCoordinator.jwtClaims("a.@@@.b").length())
    }

    // MARK: - POST /api/v1/auth/oauth

    private fun stubClient(canned: (Request) -> Response): OkHttpClient =
        OkHttpClient.Builder().addInterceptor(Interceptor { chain -> canned(chain.request()) }).build()

    private fun cannedAuth(json: String): (Request) -> Response = { req ->
        Response.Builder()
            .request(req)
            .protocol(Protocol.HTTP_1_1)
            .code(200)
            .message("OK")
            .body(json.toResponseBody("application/json".toMediaType()))
            .build()
    }

    @Test
    fun `oauth posts the provider token + consent record and caches the provider`() = runBlocking {
        val auth = SyncAuthManager(ctx).apply {
            clear()
            serverUrl = "https://test.mova.app"
        }
        var body = JSONObject()
        val client = SyncHttpClient(auth, SyncConfig(serverUrl = "https://test.mova.app"), stubClient { req ->
            body = JSONObject(req.body!!.let { okio.Buffer().also { b -> it.writeTo(b) }.readUtf8() })
            cannedAuth("""{"accessToken":"at","refreshToken":"rt","userId":"u1","email":"a@b.c","emailVerified":true}""")(req)
        })

        val result = client.oauth(
            provider = "google",
            idToken = "id-token-1",
            email = "a@b.c",
            acceptedTermsVersion = "1.0",
            acceptedPrivacyVersion = "1.1",
            ageAttested = true,
        )

        assertTrue(result.isSuccess)
        assertEquals("at", auth.accessToken)
        assertEquals("rt", auth.refreshToken)
        assertEquals("google", body.getString("provider"))
        assertEquals("id-token-1", body.getString("idToken"))
        assertEquals("a@b.c", body.getString("email"))
        assertEquals("1.0", body.getString("acceptedTermsVersion"))
        assertEquals("1.1", body.getString("acceptedPrivacyVersion"))
        assertTrue(body.getBoolean("ageAttested"))
        // §3.1: the provider that signed us in is cached so the chip renders offline.
        assertEquals(listOf("google"), auth.authProviders)
    }

    @Test
    fun `oauth omits a blank email`() = runBlocking {
        val auth = SyncAuthManager(ctx).apply {
            clear()
            serverUrl = "https://test.mova.app"
        }
        var body = JSONObject()
        val client = SyncHttpClient(auth, SyncConfig(serverUrl = "https://test.mova.app"), stubClient { req ->
            body = JSONObject(okio.Buffer().also { req.body!!.writeTo(it) }.readUtf8())
            cannedAuth("""{"accessToken":"at","refreshToken":"rt","emailVerified":true}""")(req)
        })

        val result = client.oauth(
            provider = "google",
            idToken = "t",
            email = null,
            acceptedTermsVersion = "1.0",
            acceptedPrivacyVersion = "1.1",
            ageAttested = true,
        )

        assertTrue(result.isSuccess)
        assertTrue(!body.has("email"))
    }
}
