package com.mova.ai

import com.mova.data.WhoopDao
import com.mova.data.WhoopRepository
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.lang.reflect.Proxy

/**
 * #2947: the streaming OpenAI-compatible leg used to send `temperature` + `max_tokens` unconditionally
 * and surface the provider's 400 — while the non-streaming leg already retried once with
 * `max_completion_tokens` and no temperature. Pins the retry decision and the two wire shapes the
 * streaming request builder emits.
 */
class AiCoachStreamModernParamsTest {

    private fun coach(): AiCoach {
        val dao = Proxy.newProxyInstance(
            WhoopDao::class.java.classLoader,
            arrayOf(WhoopDao::class.java),
        ) { _, method, _ ->
            throw UnsupportedOperationException("request building must not touch the repo (${method.name})")
        } as WhoopDao
        return AiCoach(WhoopRepository(dao))
    }

    private fun messages() = JSONArray().put(
        JSONObject().put("role", "system").put("content", "s"),
    ).put(
        JSONObject().put("role", "user").put("content", "u"),
    )

    private fun bodyJson(request: okhttp3.Request): JSONObject {
        val buffer = okio.Buffer()
        request.body!!.writeTo(buffer)
        return JSONObject(buffer.readUtf8())
    }

    @Test
    fun a400NamingMaxTokensJustifiesTheRetry() {
        // The exact body shape OpenAI returns for a reasoning-model request carrying max_tokens.
        val body = """{"error":{"message":"Unsupported parameter: 'max_tokens' is not supported with this model. Use 'max_completion_tokens' instead.","type":"invalid_request_error","param":"max_tokens","code":"unsupported_parameter"}}"""
        assertTrue(coach().shouldRetryOpenAiModernParams(body))
    }

    @Test
    fun a400NamingTemperatureJustifiesTheRetry() {
        val body = """{"error":{"message":"Unsupported value: 'temperature' does not support 0.6 with this model.","type":"invalid_request_error","param":"temperature","code":"unsupported_value"}}"""
        assertTrue(coach().shouldRetryOpenAiModernParams(body))
    }

    @Test
    fun anUnrelated400DoesNotRetry() {
        val body = """{"error":{"message":"The model `gpt-nope` does not exist","type":"invalid_request_error","param":"model","code":"model_not_found"}}"""
        assertFalse(coach().shouldRetryOpenAiModernParams(body))
    }

    @Test
    fun standardStreamBodyCarriesTheClassicParams() {
        val request = coach().openAiStreamRequest(
            provider = AiProvider.OPENAI,
            url = "https://api.openai.com/v1/chat/completions",
            model = "gpt-5-mini",
            messages = messages(),
            key = "k",
            customAuthHeader = CustomAiAuthHeader.BEARER,
            modernParams = false,
        )
        val body = bodyJson(request)
        assertTrue(body.getBoolean("stream"))
        assertEquals(0.6, body.getDouble("temperature"), 0.0001)
        assertEquals(4096, body.getInt("max_tokens"))
        assertFalse(body.has("max_completion_tokens"))
        assertEquals("Bearer k", request.header("Authorization"))
    }

    @Test
    fun modernStreamBodyDropsTemperatureAndUsesCompletionTokens() {
        val request = coach().openAiStreamRequest(
            provider = AiProvider.OPENAI,
            url = "https://api.openai.com/v1/chat/completions",
            model = "o4-mini",
            messages = messages(),
            key = "k",
            customAuthHeader = CustomAiAuthHeader.BEARER,
            modernParams = true,
        )
        val body = bodyJson(request)
        assertTrue(body.getBoolean("stream"))
        assertEquals(4096, body.getInt("max_completion_tokens"))
        assertFalse("classic cap must not leak into the modern shape", body.has("max_tokens"))
        assertFalse("temperature is rejected by reasoning models", body.has("temperature"))
    }
}
