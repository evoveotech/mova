import XCTest
@testable import StrandAnalytics
import WhoopProtocol

/// Unit tests for the shared windowed step kernel `StepsCounter.stepsInWindow` (#398). The same
/// wrap-aware positive-delta math the daily total uses (see StepsDailyTests), but exercised directly and
/// order-independently so a manual-workout window can reuse it. Returns the RAW motion-tick total (before
/// the caller's `stepTicksPerStep` calibration). Mirrors the Android StepsCounterTest vectors value-for-value.
final class StepsCounterTests: XCTestCase {

    private func step(_ ts: Int, _ counter: Int, _ activityClass: Int? = nil) -> StepSample {
        StepSample(ts: ts, counter: counter, activityClass: activityClass)
    }

    func testSumsPositiveConsecutiveDeltas() {
        // counters 100 -> 150 -> 220 => deltas 50 + 70 = 120
        XCTAssertEqual(StepsCounter.stepsInWindow([step(0, 100), step(60, 150), step(120, 220)]), 120)
    }

    func testSortsUnorderedInput() {
        // Same three samples shuffled — the kernel sorts by ts, so the result is identical (120).
        XCTAssertEqual(StepsCounter.stepsInWindow([step(120, 220), step(0, 100), step(60, 150)]), 120)
    }

    func testHandlesU16Wraparound() {
        // 65500 -> 20 wraps: (20 - 65500) & 0xFFFF = 56, a small real increment; then 20 -> 80 => 60.
        XCTAssertEqual(StepsCounter.stepsInWindow([step(0, 65_500), step(60, 20), step(120, 80)]), 116)
    }

    func testFewerThanTwoSamplesIsNil() {
        XCTAssertNil(StepsCounter.stepsInWindow([]))
        XCTAssertNil(StepsCounter.stepsInWindow([step(0, 100)]))
    }

    func testNoForwardMovementIsNil() {
        // Flat counter across the window => no positive delta => nil (not 0).
        XCTAssertNil(StepsCounter.stepsInWindow([step(0, 500), step(60, 500), step(120, 500)]))
    }

    func testDropsBigGapDeltaAsBoundary() {
        // A jump >= 512 (sync-gap / reboot boundary) is dropped; the real 40 + 30 survive.
        // 100 -> 140 (=40) -> 5000 (=4860, dropped) -> 5030 (=30) => 70.
        XCTAssertEqual(StepsCounter.stepsInWindow(
            [step(0, 100), step(60, 140), step(120, 5_000), step(180, 5_030)]), 70)
    }

    func testMaxStepDeltaBoundaryIsExclusive() {
        // Exactly maxStepDelta (512) is dropped; 511 counts.
        XCTAssertEqual(StepsCounter.stepsInWindow([step(0, 0), step(128, 512)]), nil)   // absolute guard
        XCTAssertEqual(StepsCounter.stepsInWindow([step(0, 0), step(128, 511)]), 511)
    }

    func testRejectsPhysicallyImpossibleOneSecondSpikeButAllowsSameTicksAcrossTime() {
        XCTAssertNil(StepsCounter.stepsInWindow([step(0, 100), step(1, 107)]))
        XCTAssertEqual(StepsCounter.stepsInWindow([step(0, 100), step(2, 107)]), 7)
        XCTAssertEqual(StepsCounter.stepsInWindow([step(0, 100), step(1, 104)]), 4)
    }

    func testClassedStreamCountsOnlyWalkAndRunDeltas() {
        // Attribute each counter delta to the later sample, matching the strap's per-record class.
        // still: +10 ignored; walk: +20; run: +15; unknown: +25 ignored => 35 locomotion ticks.
        XCTAssertEqual(StepsCounter.stepsInWindow([
            step(0, 100, 0),
            step(10, 110, 0),
            step(20, 130, 1),
            step(30, 145, 2),
            step(40, 170, nil),
        ]), 35)
    }

    func testLegacyUnclassedStreamKeepsCounterFallback() {
        // Rows written before activityClass existed must retain their historical estimate.
        XCTAssertEqual(StepsCounter.stepsInWindow([
            step(0, 100), step(10, 140), step(20, 170),
        ]), 70)
    }

    // ── fitTicksPerStep: the @57 divisor auto-fit ────────────────────────────────────────────
    // Expected literals are oracle-verified against THIS Swift implementation (the Kotlin
    // StepsCounterTest pins the same numbers), so any drift in the weighted-median fit trips here.

    private func tick(_ ticks: Double, _ steps: Double) -> StepsCounter.TickCalibrationPoint {
        StepsCounter.TickCalibrationPoint(ticks: ticks, steps: steps)
    }

    func testTickFitFromRealOverlapDays() {
        // A real 5/MG + Apple Health overlap: ticks ran ~2.1×/step on the well-covered days; the two
        // low-tick days (partial strap coverage) keep enough overlap to join but vote with their
        // smaller side, so the weighted median still lands on the true ratio.
        let fit = StepsCounter.fitTicksPerStep([
            tick(1970, 5837), tick(2242, 8823), tick(9676, 4615), tick(11578, 5350),
        ])
        XCTAssertNotNil(fit)
        XCTAssertEqual(fit!.coefficient, 2.096641386782232, accuracy: 1e-12)
        XCTAssertEqual(fit!.sampleDays, 4)
    }

    func testTickFitNeedsThreeUsableDays() {
        let pts = [tick(9676, 4615), tick(11578, 5350)]
        XCTAssertNil(StepsCounter.fitTicksPerStep(pts))
        XCTAssertEqual(StepsCounter.usableTickCalibrationDays(pts), 2)
    }

    func testTickFitFiltersCoverageArtifacts() {
        // A strap barely worn (50 ticks) and a phone barely present (100 steps) both fall below the
        // fit floor, leaving the three honest 2.0× days to drive the fit alone.
        let pts = [
            tick(8000, 4000), tick(12000, 6000), tick(6000, 3000),
            tick(50, 9000), tick(9000, 100),
        ]
        XCTAssertEqual(StepsCounter.usableTickCalibrationDays(pts), 3)
        XCTAssertEqual(StepsCounter.fitTicksPerStep(pts)?.coefficient ?? 0, 2.0, accuracy: 1e-12)
    }

    func testTickFitClampsToManualRange() {
        // An all-50× window clamps to the stepper ceiling; an all-0.1× window clamps to the floor —
        // a fit can never write a divisor the Settings UI itself rejects.
        let hi = [tick(10000, 200), tick(15000, 300), tick(20000, 400)]
        XCTAssertEqual(StepsCounter.fitTicksPerStep(hi)?.coefficient ?? 0, 30.0, accuracy: 1e-12)
        let lo = [tick(200, 2000), tick(300, 3000), tick(400, 4000)]
        XCTAssertEqual(StepsCounter.fitTicksPerStep(lo)?.coefficient ?? 0, 0.5, accuracy: 1e-12)
    }

    func testTickFitDampensCoverageOutliers() {
        // A phone-left-home day (ratio 33×) and a strap-off afternoon (ratio 0.03×) vote with their
        // SMALLER side — 300 and 210 vs the honest days' thousands — so the median lands on 2.0.
        let pts = [
            tick(8000, 4000), tick(12000, 6000), tick(9000, 4500),
            tick(10000, 300), tick(210, 7000),
        ]
        XCTAssertEqual(StepsCounter.usableTickCalibrationDays(pts), 5)
        XCTAssertEqual(StepsCounter.fitTicksPerStep(pts)?.coefficient ?? 0, 2.0, accuracy: 1e-12)
    }
}
