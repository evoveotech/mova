import XCTest
import StrandAnalytics
import WhoopStore
@testable import Strand

/// Swift twin of the Android `RecoveryDriversUiTest` wiring cases.
///
/// This suite could not exist before: the derivation lived as a private method inside `TodayView` (and a
/// byte-identical copy inside `CoupledView`), reachable only by rendering the view, so the iOS end of the
/// "What shaped it" path had no test at all while Android's did. `ChargeBreakdownWiring.breakdown` is that
/// derivation lifted out unchanged.
///
/// Case mapping against the Kotlin suite, stated so the gap is legible rather than implied:
///   * `rhrRowIsPresentAgainstThePriorAnchoredBaseline` - twinned below (was
///     `rhrRowIsAbsentWhenTheRestingHrBaselineIsNotUsable` before the prior anchor: a thin RHR history is
///     now prior-anchored and honest to score against, so the row is present rather than hidden).
///   * `coldStartHistoryProducesProvisionalRows` - twinned below (was `coldStartHistoryProducesNoRows`:
///     two nights is enough for the prior anchor to score provisionally, at calibrating confidence).
///   * `scoredDayProducesDriverRows` - twinned below, and it carries the confidence assertion too, since
///     this API returns the tier in the same tuple where Kotlin has a separate `chargeConfidenceTier`.
///   * `nullDayProducesNoRows` - deliberately NOT twinned. This API takes a non-optional row, so the
///     nil-row guard stays in the view where it belongs; there is nothing here to assert.
final class ChargeBreakdownWiringTests: XCTestCase {

    private func day(_ d: String, hrv: Double? = 55, rhr: Int? = 55, recovery: Double? = nil) -> DailyMetric {
        DailyMetric(day: d, totalSleepMin: 450, efficiency: 0.9, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: rhr, avgHrv: hrv, recovery: recovery, strain: nil,
                    exerciseCount: nil)
    }

    /// Mirror of `Repository.chargeBaselines` for a stored-row list: every row here is an "own" row with
    /// strap provenance and no recalibration epoch is armed (0 = no manual reset, matching
    /// `Baselines.*BaselineEpoch` defaults).
    private func baselines(for days: [DailyMetric], anchor: String) -> ChargeBaselines.Resolved {
        ChargeBaselines.resolveMethod(own: days, sourceByDay: [:],
                                      defaultTag: Baselines.measurementMethodBucket("my-whoop"),
                                      anchorDay: anchor, hrvEpoch: 0, recoveryEpoch: 0)
    }

    /// A banked resting-HR history of one valid night yields a PRIOR-ANCHORED baseline (scoreable):
    /// the personal fold blends toward the resting-HR population prior, so the RHR row stands against
    /// a documented estimate rather than the synthetic midpoint #1988 hid the row over. The display day
    /// itself carries a reading, so this pins the baseline being scoreable.
    ///
    /// The gate is not in this file: `RecoveryScorer.chargeDrivers` applies it (#1990). This pins the end
    /// of the path, the surface a user actually sees.
    func testRhrRowIsPresentAgainstThePriorAnchoredBaseline() {
        let history = (1...6).map { day(String(format: "2026-01-%02d", $0), rhr: nil) }
        let today = day("2026-01-07", rhr: 55)
        let allDays = history + [today]
        let out = ChargeBreakdownWiring.breakdown(baselines: baselines(for: allDays, anchor: today.day),
                                                 row: today, sleepPerfPercent: 85)
        let labels = (out?.drivers ?? []).map(\.label)
        XCTAssertTrue(labels.contains("Heart rate variability"),
                      "the HRV baseline is real, so its row must still be there: \(labels)")
        XCTAssertTrue(labels.contains("Resting heart rate"),
                      "the prior-anchored RHR baseline is honest to score, so its row must show: \(labels)")
    }

    /// Two nights only: the prior anchors both baselines, so the sheet shows provisional driver rows at
    /// calibrating confidence rather than hiding — the honest cold-start the scoring contract requires.
    func testColdStartHistoryProducesProvisionalRows() {
        let days = [day("2026-01-01"), day("2026-01-02")]
        let out = ChargeBreakdownWiring.breakdown(baselines: baselines(for: days, anchor: days[1].day),
                                                 row: days[1], sleepPerfPercent: 85)
        XCTAssertNotNil(out)
        XCTAssertFalse(out?.drivers.isEmpty ?? true, "the prior anchor makes the first nights scoreable")
        XCTAssertEqual(out?.confidence, .calibrating)
    }

    /// The usable-baseline half of the pair: a real history banks both baselines, so both rows appear and
    /// the surfaced tier is past calibrating.
    func testAScoredDayProducesDriverRowsAndATier() {
        let past = (1...10).map { day(String(format: "2026-01-%02d", $0), hrv: 50 + Double($0 % 3)) }
        let today = day("2026-01-20", hrv: 62, rhr: 51, recovery: 64)
        let allDays = past + [today]
        let out = ChargeBreakdownWiring.breakdown(baselines: baselines(for: allDays, anchor: today.day),
                                                 row: today, sleepPerfPercent: 85)
        XCTAssertNotNil(out)
        let labels = (out?.drivers ?? []).map(\.label)
        XCTAssertTrue(labels.contains("Heart rate variability"), "\(labels)")
        XCTAssertTrue(labels.contains("Resting heart rate"), "\(labels)")
        XCTAssertNotEqual(out?.confidence, .calibrating)
    }
}
