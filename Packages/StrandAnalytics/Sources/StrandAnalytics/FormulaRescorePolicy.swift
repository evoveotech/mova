import Foundation

/// Spec 041: the "formula epoch" — a durable, versioned whole-history rescore.
///
/// Until now every full-history re-score was wired per fix behind its own one-shot flag
/// (#313 PART B `runEffortRescoreIfNeeded`, #747 sleep-wear repair, the charge-method repair).
/// When the NEXT scoring-formula change shipped there was no general mechanism: stored scores
/// from the old formula kept showing. This policy is the fix — a single bump-on-change integer
/// each install stamps into settings once its whole history has been recomputed under it. A
/// formula update then needs exactly one change: bump `currentFormulaVersion`. Every install
/// re-scores its full history exactly once, through the existing paced `analyzeRecent` pass.
///
/// The stamp is deliberately PER-DEVICE and NOT synced: each device holds its own store and
/// rescores it. Twin of the Kotlin `FormulaRescorePolicy` — the key literal and the owed rule
/// must stay byte-identical (oracle-pinned in `Tools/FormulaOracle`).
public enum FormulaRescorePolicy {
    /// Bump-on-change formula epoch. Starts at 1: today's math is the baseline. Every scoring-
    /// formula change increments it by one, which is what makes "was the whole history already
    /// recomputed under THIS math" answerable by comparison rather than by another bespoke flag.
    public static let currentFormulaVersion = 1

    /// Settings key for the highest formula epoch this device's store has been fully rescored
    /// under. Absent means "never" — every store predates the epoch mechanism, so absent owes a
    /// pass. Shared literal with Kotlin `FormulaRescorePolicy.APPLIED_VERSION_KEY`.
    public static let appliedVersionKey = "intelligence.formulaRescore.appliedVersion"

    /// Owed when the stored stamp is absent or lower than the current epoch. `nil` maps to 0 so
    /// a store that predates the mechanism always owes one pass; any newer stamp settles it.
    /// The rule is intentionally a pure comparison — the oracle sweeps the full input space.
    /// Kotlin twin: `FormulaRescorePolicy.isRescoreOwed`.
    public static func isRescoreOwed(appliedVersion: Int?) -> Bool {
        (appliedVersion ?? 0) < currentFormulaVersion
    }
}
