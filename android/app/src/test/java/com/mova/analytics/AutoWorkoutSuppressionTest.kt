package com.mova.analytics

import com.mova.ui.AutoWorkoutPrefs
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Parity tests for [AutoWorkoutDetector.isSuppressed] (spec 023 FR-01/02) — mirrors
 * Packages/StrandAnalytics/Tests/StrandAnalyticsTests/AutoWorkoutSuppressionTests.swift.
 *
 * The `SWIFT_ORACLE` literal below is the verbatim stdout of the standalone-compiled Swift twin
 * (`swiftc -O` over the same matrix) per the cross-platform oracle contract; the test parses it
 * and asserts Kotlin produces identical results.
 */
class AutoWorkoutSuppressionTest {

    // Verbatim stdout of the Swift oracle for candidate 1000:2000 (suppression) and the
    // token->span parser. DO NOT edit to "fix" a Kotlin result — fix the Kotlin code instead.
    private val SWIFT_ORACLE = """
        exact=true
        drift_start_back=true
        drift_both=true
        dismissed_contains=true
        candidate_contains=true
        one_sec_overlap=true
        touch_after=false
        touch_before=false
        disjoint_multi=false
        empty=false
        token 1000:2000 -> 1000:2000
        token 995:1998 -> 995:1998
        token bad -> nil
        token 1:2:3 -> nil
        token :5:10 -> 5:10
        token 1::2 -> 1:2
        token 1:2: -> 1:2
        token 5:5 -> nil
        token 9:4 -> nil
        token 0007:0009 -> 7:9
        token +3:8 -> 3:8
        token  1:2 -> nil
    """.trimIndent()

    private fun candidate() =
        AutoWorkoutDetector.DetectedWorkout(1_000L, 2_000L, avgBpm = 140, peakBpm = 160, durationMin = 16)

    @Test fun suppressionMatchesSwiftOracle() {
        val expected = linkedMapOf<String, Boolean>()
        val tokenExpected = linkedMapOf<String, String>()
        SWIFT_ORACLE.lines().map { it.trim() }.filter { it.isNotEmpty() }.forEach { line ->
            if (line.startsWith("token ")) {
                val (tok, result) = line.removePrefix("token ").split(" -> ")
                tokenExpected[tok] = result
            } else {
                val (name, result) = line.split("=")
                expected[name] = result.toBoolean()
            }
        }

        val spans: Map<String, List<Pair<Long, Long>>> = mapOf(
            "exact" to listOf(1_000L to 2_000L),
            "drift_start_back" to listOf(995L to 1_998L),
            "drift_both" to listOf(1_001L to 2_004L),
            "dismissed_contains" to listOf(900L to 2_100L),
            "candidate_contains" to listOf(1_050L to 1_950L),
            "one_sec_overlap" to listOf(1_999L to 2_000L),
            "touch_after" to listOf(2_000L to 3_000L),
            "touch_before" to listOf(500L to 1_000L),
            "disjoint_multi" to listOf(100L to 900L, 2_500L to 3_000L),
            "empty" to emptyList(),
        )
        assertEquals("oracle names vs Kotlin matrix drifted", expected.keys, spans.keys)
        for ((name, dismissed) in spans) {
            assertEquals(
                "case $name",
                expected[name],
                AutoWorkoutDetector.isSuppressed(candidate(), dismissed),
            )
        }

        val tokens = listOf(
            "1000:2000", "995:1998", "bad", "1:2:3", ":5:10", "1::2", "1:2:", "5:5", "9:4",
            "0007:0009", "+3:8", " 1:2",
        )
        assertEquals(tokenExpected.keys.toList(), tokens)
        for (t in tokens) {
            val parsed = AutoWorkoutPrefs.spanFromToken(t)
            val rendered = parsed?.let { "${it.first}:${it.second}" } ?: "nil"
            assertEquals("token $t", tokenExpected[t], rendered)
        }
    }
}
