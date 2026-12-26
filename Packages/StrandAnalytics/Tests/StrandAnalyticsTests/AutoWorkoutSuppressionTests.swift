import XCTest
@testable import StrandAnalytics

/// Parity tests for `AutoWorkoutDetector.isSuppressed` (spec 023 FR-01/02) — mirrors
/// android/.../AutoWorkoutSuppressionTest.kt case-for-case so both platforms apply the same
/// half-open overlap rule to dismissed spans. The Kotlin side embeds this file's oracle output
/// verbatim.
final class AutoWorkoutSuppressionTests: XCTestCase {

    private func cand(_ s: Int, _ e: Int) -> DetectedWorkout {
        DetectedWorkout(startSec: s, endSec: e, avgBpm: 140, peakBpm: 160, durationMin: (e - s) / 60)
    }

    private func span(_ s: Int, _ e: Int) -> SavedWorkoutSpan {
        SavedWorkoutSpan(startSec: s, endSec: e)
    }

    func testExactMatchSuppresses() {
        XCTAssertTrue(AutoWorkoutDetector.isSuppressed(
            candidate: cand(1_000, 2_000), dismissedSpans: [span(1_000, 2_000)]))
    }

    func testDriftedEdgesStillSuppress() {
        // The reported bug: the same physical bout re-detected with edges moved by sync backfill.
        for (ds, de) in [(995, 1_998), (1_001, 2_004), (900, 2_100), (1_050, 1_950),
                         (999, 2_000), (1_000, 2_001), (990, 1_300)] {
            XCTAssertTrue(AutoWorkoutDetector.isSuppressed(
                candidate: cand(1_000, 2_000), dismissedSpans: [span(ds, de)]),
                          "drifted span \(ds):\(de) should suppress")
        }
    }

    func testTouchingEndpointDoesNotSuppress() {
        // Half-open semantics: two bouts that only touch at an endpoint are distinct.
        XCTAssertFalse(AutoWorkoutDetector.isSuppressed(
            candidate: cand(1_000, 2_000), dismissedSpans: [span(2_000, 3_000)]))
        XCTAssertFalse(AutoWorkoutDetector.isSuppressed(
            candidate: cand(1_000, 2_000), dismissedSpans: [span(500, 1_000)]))
    }

    func testDisjointSpansDoNotSuppress() {
        XCTAssertFalse(AutoWorkoutDetector.isSuppressed(
            candidate: cand(1_000, 2_000),
            dismissedSpans: [span(100, 900), span(2_500, 3_000)]))
    }

    func testEmptyDismissedListNeverSuppresses() {
        XCTAssertFalse(AutoWorkoutDetector.isSuppressed(
            candidate: cand(1_000, 2_000), dismissedSpans: []))
    }

    func testMergedWindowContainingDismissedBoutSuppresses() {
        // Accepted tradeoff (spec FR-03): a merged window swallowing a dismissed bout is hidden;
        // the new bout resurfaces once it no longer merges.
        XCTAssertTrue(AutoWorkoutDetector.isSuppressed(
            candidate: cand(1_000, 3_000), dismissedSpans: [span(1_400, 1_600)]))
    }
}
