package com.mova.analytics

/**
 * Spec 041: the "formula epoch" — a durable, versioned whole-history rescore.
 *
 * Until now every full-history re-score was wired per fix behind its own one-shot flag
 * (#313 PART B `runEffortRescoreIfNeeded`, the sleep-wear repair, the charge-method repair).
 * When the NEXT scoring-formula change shipped there was no general mechanism: stored scores
 * from the old formula kept showing. This policy is the fix — a single bump-on-change integer
 * each install stamps into preferences once its whole history has been recomputed under it. A
 * formula update then needs exactly one change: bump [CURRENT_FORMULA_VERSION]. Every install
 * re-scores its full history exactly once, through the existing serialised `analyzeRecent` pass.
 *
 * The stamp is deliberately PER-DEVICE and NOT synced: each device holds its own store and
 * rescores it. Twin of the Swift `FormulaRescorePolicy` — the key literal and the owed rule are
 * byte-identical (oracle-pinned by `Tools/FormulaOracle` → `FormulaRescorePolicyTest`).
 */
object FormulaRescorePolicy {
    /** Bump-on-change formula epoch. Starts at 1: today's math is the baseline. Every scoring-
     *  formula change increments it by one, which is what makes "was the whole history already
     *  recomputed under THIS math" answerable by comparison rather than by another bespoke flag. */
    const val CURRENT_FORMULA_VERSION: Int = 1

    /** Preferences key for the highest formula epoch this device's store has been fully rescored
     *  under. Absent means "never" — every store predates the epoch mechanism, so absent owes a
     *  pass. Shared literal with Swift `FormulaRescorePolicy.appliedVersionKey`. */
    const val APPLIED_VERSION_KEY: String = "intelligence.formulaRescore.appliedVersion"

    /** Owed when the stored stamp is absent or lower than the current epoch. `null` maps to 0 so
     *  a store that predates the mechanism always owes one pass; any newer stamp settles it.
     *  The rule is intentionally a pure comparison — the oracle sweeps the full input space. */
    fun isRescoreOwed(appliedVersion: Int?): Boolean =
        (appliedVersion ?: 0) < CURRENT_FORMULA_VERSION
}
