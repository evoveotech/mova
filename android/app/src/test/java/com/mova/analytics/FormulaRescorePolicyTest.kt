package com.mova.analytics

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Pins the spec-041 `FormulaRescorePolicy` against the Swift `StrandAnalytics` twin BY ORACLE: the
 * expected block below is the verbatim stdout of `Tools/FormulaOracle` (`swift run`) — the owed rule
 * swept over the full stamp space plus the two shared literals. Regenerate the literal from the Swift
 * side; never edit it to make this pass. The mirror literals live in
 * `FormulaRescorePolicyTests.swift`, so both directions of drift are covered.
 */
class FormulaRescorePolicyTest {

    private fun actual(): String {
        val stamps = listOf<Pair<String, Int?>>(
            "absent" to null, "neg1" to -1, "zero" to 0, "one" to 1, "two" to 2, "intMax" to Int.MAX_VALUE,
        )
        val sb = StringBuilder()
        sb.append("current=${FormulaRescorePolicy.CURRENT_FORMULA_VERSION}\n")
        sb.append("key=${FormulaRescorePolicy.APPLIED_VERSION_KEY}\n")
        for ((label, stamp) in stamps) {
            sb.append("owed.$label=${FormulaRescorePolicy.isRescoreOwed(stamp)}\n")
        }
        return sb.toString()
    }

    // Verbatim stdout of `cd Tools/FormulaOracle && swift run` — regenerate there, never hand-edit.
    private val expected = """
current=1
key=intelligence.formulaRescore.appliedVersion
owed.absent=true
owed.neg1=true
owed.zero=true
owed.one=false
owed.two=false
owed.intMax=false

""".trimIndent()

    @Test
    fun owedRuleMatchesSwiftOracleOverTheWholeStampSpace() {
        assertEquals(expected, actual())
    }

    /// A mid-pass kill means the stamp was never written — the next launch must still owe the pass.
    /// Same discipline as the rescore-owed watermark: only a pass that reached the end may stamp.
    @Test
    fun unstampedStoreStaysOwedUntilAPassCompletes() {
        var applied: Int? = null
        assertEquals(true, FormulaRescorePolicy.isRescoreOwed(applied))
        // killed pass → stamp untouched
        assertEquals(true, FormulaRescorePolicy.isRescoreOwed(applied))
        // completed pass stamps the epoch → settled, even across launches
        applied = FormulaRescorePolicy.CURRENT_FORMULA_VERSION
        assertEquals(false, FormulaRescorePolicy.isRescoreOwed(applied))
    }
}
