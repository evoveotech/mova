import XCTest
@testable import StrandAnalytics

/// Pins `FormulaRescorePolicy` (spec 041): the bump-on-change formula epoch whose stamp settles
/// "has the whole history been recomputed under THIS math". The literals mirror the Kotlin
/// `FormulaRescorePolicyTest`, whose expected block is the verbatim stdout of
/// `Tools/FormulaOracle` run over the same stamp space — both directions of drift are covered.
final class FormulaRescorePolicyTests: XCTestCase {

    /// The epoch mechanism starts at 1 and the stamp key is the shared cross-platform literal —
    /// renaming either silently re-owes every install (version) or orphans every stamp (key).
    func testEpochAndKeyAreTheSharedLiterals() {
        XCTAssertEqual(FormulaRescorePolicy.currentFormulaVersion, 1)
        XCTAssertEqual(FormulaRescorePolicy.appliedVersionKey, "intelligence.formulaRescore.appliedVersion")
    }

    /// Owed-rule sweep — the same six stamps `Tools/FormulaOracle` prints and the Kotlin test pins:
    /// absent and every stamp below the current epoch owe a pass; equal and above settle it.
    func testOwedRuleMatchesTheOracleTable() {
        XCTAssertTrue(FormulaRescorePolicy.isRescoreOwed(appliedVersion: nil))
        XCTAssertTrue(FormulaRescorePolicy.isRescoreOwed(appliedVersion: -1))
        XCTAssertTrue(FormulaRescorePolicy.isRescoreOwed(appliedVersion: 0))
        XCTAssertFalse(FormulaRescorePolicy.isRescoreOwed(appliedVersion: 1))
        XCTAssertFalse(FormulaRescorePolicy.isRescoreOwed(appliedVersion: 2))
        XCTAssertFalse(FormulaRescorePolicy.isRescoreOwed(appliedVersion: Int.max))
    }

    /// A pass killed mid-run never writes the stamp, so the next launch must still owe — the same
    /// discipline as the rescore-owed watermark. Only a pass that reached the end may stamp.
    func testUnstampedStoreStaysOwedUntilAPassCompletes() {
        var applied: Int? = nil
        XCTAssertTrue(FormulaRescorePolicy.isRescoreOwed(appliedVersion: applied))
        // killed pass → stamp untouched → still owed on the next evaluation
        XCTAssertTrue(FormulaRescorePolicy.isRescoreOwed(appliedVersion: applied))
        // completed pass stamps the epoch → settled
        applied = FormulaRescorePolicy.currentFormulaVersion
        XCTAssertFalse(FormulaRescorePolicy.isRescoreOwed(appliedVersion: applied))
    }
}
