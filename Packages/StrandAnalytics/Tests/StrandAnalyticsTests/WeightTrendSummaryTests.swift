import Foundation
import XCTest
@testable import StrandAnalytics

/// Spec 031 — `WeightTrendSummary`, `GoalMeasure` and `GoalMilestones` (the ported subsets).
/// Fixtures mirror `Tools/WeightOracle` so drift against the Kotlin twin surfaces here.
final class WeightTrendSummaryTests: XCTestCase {

    private let zone = TimeZone(secondsFromGMT: 0)!

    private func at(_ y: Int, _ mo: Int, _ d: Int) -> Date {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        return cal.date(from: DateComponents(year: y, month: mo, day: d, hour: 12))!
    }

    /// The oracle fixture: 35 daily weigh-ins declining 0.14 kg/day with sinusoidal noise,
    /// plus one plausible spike (120 kg — folds) and one garbage reading (0 — dropped).
    private var weighIns: [(date: Date, value: Double)] {
        var list: [(date: Date, value: Double)] = []
        for i in 0..<35 {
            let date = at(2026, 11, 15).addingTimeInterval(Double(i) * 86_400)
            let value = 82.0 - 0.14 * Double(i) + 0.6 * sin(Double(i) * 1.7)
            list.append((date: date, value: value))
        }
        list.append((date: at(2026, 12, 5), value: 120.0))
        list.append((date: at(2026, 12, 6), value: 0.0))
        return list
    }

    // MARK: - summarize

    func testSummarizeFullSeries() {
        let s = WeightTrendSummary.summarize(weighIns, now: at(2026, 12, 20))
        XCTAssertNotNil(s)
        XCTAssertEqual(s!.latestKg, 77.809642, accuracy: 1e-5)
        XCTAssertEqual(s!.trendKg, 80.019610, accuracy: 1e-5)
        XCTAssertTrue(s!.isTrendReliable)
        XCTAssertEqual(s!.change7dKg!, -1.251124, accuracy: 1e-5)
        XCTAssertEqual(s!.change30dKg!, -1.891783, accuracy: 1e-5)
        XCTAssertEqual(s!.ratePerWeekKg!, -0.220564, accuracy: 1e-5)
        XCTAssertEqual(s!.readingCount, 36, "the 0-kg reading is dropped, the 120-kg folds")
    }

    func testSummarizeSparseIsUnreliableAndHasNoDeltas() {
        let s = WeightTrendSummary.summarize(
            [(at(2026, 12, 18), 80.0), (at(2026, 12, 19), 80.2), (at(2026, 12, 20), 80.1)],
            now: at(2026, 12, 20))
        XCTAssertNotNil(s)
        XCTAssertFalse(s!.isTrendReliable, "3 readings < trendReliableAfter=4")
        XCTAssertNil(s!.change7dKg, "a 2-day history has no 7-day trend to compare")
        XCTAssertNil(s!.ratePerWeekKg, "not enough span/points to fit a rate")
    }

    func testSummarizeEmptyAndAllImplausible() {
        XCTAssertNil(WeightTrendSummary.summarize([], now: at(2026, 12, 20)))
        XCTAssertNil(WeightTrendSummary.summarize(
            [(at(2026, 12, 20), 0.0), (at(2026, 12, 20), 600.0)], now: at(2026, 12, 20)))
    }

    func testSmoothedSeriesKeepsOneCentrePerPlausibleReading() {
        let smoothed = WeightTrendSummary.smoothedSeries(weighIns)
        XCTAssertEqual(smoothed.count, 36)
        XCTAssertEqual(smoothed.first?.date, at(2026, 11, 15))
        XCTAssertEqual(smoothed.last?.value ?? 0, 80.019610, accuracy: 1e-5,
                       "last centre equals summarize's trendKg — same fold, never two smoothings")
    }

    // MARK: - GoalMeasure folds

    func testFlatSeriesFoldIsFlat() {
        XCTAssertEqual(GoalMeasure.smoothedSeries([80, 80, 80, 80], cfg: GoalMeasure.weightTrend),
                       [80, 80, 80, 80])
    }

    func testDatedFoldDecaysPerDayNotPerReading() {
        let gappy: [(date: Date, value: Double)] = [
            (at(2026, 10, 1), 85.0), (at(2026, 10, 8), 84.6), (at(2026, 10, 22), 83.9),
            (at(2026, 11, 3), 83.4), (at(2026, 11, 4), 84.1), (at(2026, 12, 1), 82.0),
        ]
        let centres = GoalMeasure.smoothedSeries(dated: gappy, cfg: GoalMeasure.weightTrend)
        XCTAssertEqual(centres.count, 6)
        XCTAssertEqual(centres[1], 84.846229, accuracy: 1e-5, "7-day gap → heavier decay")
        XCTAssertEqual(centres[5], 82.276324, accuracy: 1e-5)
    }

    func testPlausibilityBoundsRejectOnlyImpossible() {
        XCTAssertFalse(GoalMeasure.isPlausible(0, cfg: GoalMeasure.weightTrend))
        XCTAssertFalse(GoalMeasure.isPlausible(500, cfg: GoalMeasure.weightTrend))
        XCTAssertFalse(GoalMeasure.isPlausible(.infinity, cfg: GoalMeasure.weightTrend))
        XCTAssertTrue(GoalMeasure.isPlausible(120, cfg: GoalMeasure.weightTrend),
                      "a real reading inside 25–400 is folded, not policed")
    }

    func testSmoothedTrendReliabilityFloor() {
        XCTAssertEqual(GoalMeasure.smoothedTrend([80, 80, 80], cfg: GoalMeasure.weightTrend)?.isReliable,
                       false, "3 < trendReliableAfter")
        XCTAssertEqual(GoalMeasure.smoothedTrend([80, 80, 80, 80], cfg: GoalMeasure.weightTrend)?.isReliable,
                       true)
        XCTAssertNil(GoalMeasure.smoothedTrend([], cfg: GoalMeasure.weightTrend))
    }

    // MARK: - GoalMilestones.observedRatePerDay

    private func sample(_ d: Date, _ v: Double) -> GoalMilestones.Sample {
        GoalMilestones.Sample(date: d, value: v)
    }

    func testRateFitsLinearSeries() {
        let now = at(2026, 12, 20)
        let fitted = (0..<20).map { i in
            sample(at(2026, 12, 1).addingTimeInterval(Double(i) * 86_400), 82.0 - 0.12 * Double(i))
        }
        XCTAssertEqual(GoalMilestones.observedRatePerDay(series: fitted, now: now)!,
                       -0.12, accuracy: 1e-6)
    }

    func testRateNeedsPointsAndSpan() {
        let now = at(2026, 12, 20)
        XCTAssertNil(GoalMilestones.observedRatePerDay(
            series: [sample(at(2026, 12, 1), 80), sample(at(2026, 12, 10), 79.5)], now: now),
            "2 points < minimumRatePoints")
        XCTAssertNil(GoalMilestones.observedRatePerDay(
            series: (0..<10).map { i in
                sample(at(2026, 12, 19).addingTimeInterval(Double(i) * 86_400), 80)
            }, now: now),
            "10 points spanning 9 days < required span")
    }

    func testRateIgnoresSamplesOutsideWindow() {
        let now = at(2026, 12, 20)
        var series = (0..<20).map { i in
            sample(at(2026, 12, 1).addingTimeInterval(Double(i) * 86_400), 82.0 - 0.12 * Double(i))
        }
        series.append(sample(at(2026, 1, 1), 999.0))   // far outside the 28-day window
        XCTAssertEqual(GoalMilestones.observedRatePerDay(series: series, now: now)!,
                       -0.12, accuracy: 1e-6)
    }
}
