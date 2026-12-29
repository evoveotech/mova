import Foundation
import XCTest
@testable import StrandAnalytics
import WhoopStore

/// Spec 031 — `WeightSeries` union resolver. Mirrors the Kotlin test cases and the
/// `Tools/WeightOracle` fixtures (the oracle literal is the byte-identical contract; these
/// pin behaviour in `swift test` without the tool).
final class WeightSeriesTests: XCTestCase {

    private let zone = TimeZone(secondsFromGMT: 0)!

    private let importedDays: [(day: String, value: Double)] = [
        ("2026-12-01", 82.40), ("2026-12-02", 82.10), ("2026-12-03", 81.95),
        ("2026-12-05", 81.70), ("2026-12-06", 81.60),
    ]
    private let manualDays: [(day: String, value: Double)] = [
        ("2026-12-02", 82.55), ("2026-12-05", 81.20), ("2026-12-07", 81.05),
    ]

    // MARK: - merge: manual wins a shared day, imported fills the rest

    func testMergeManualWinsSharedDay() {
        let merged = WeightSeries.merge(manual: manualDays, imported: importedDays)
        XCTAssertEqual(merged.map(\.day),
                       ["2026-12-01", "2026-12-02", "2026-12-03", "2026-12-05",
                        "2026-12-06", "2026-12-07"], "oldest day first")
        XCTAssertEqual(merged[1].value, 82.55)
        XCTAssertEqual(merged[1].source, .manual, "manual overwrites the imported day")
        XCTAssertEqual(merged[3].value, 81.20)
        XCTAssertEqual(merged[3].source, .manual)
        XCTAssertEqual(merged[0].source, .appleHealth, "imported-only days keep their tier")
    }

    func testMergeEmptyInputs() {
        XCTAssertTrue(WeightSeries.merge(manual: [], imported: []).isEmpty)
        XCTAssertEqual(WeightSeries.merge(manual: manualDays, imported: []).map(\.source),
                       [.manual, .manual, .manual])
    }

    // MARK: - mergeEntries: every weigh-in a row; imported days without a weigh-in

    func testMergeEntriesListsEveryWeighInAndSkipsCoveredImportedDays() {
        let manual = [
            BodyWeightRow(id: "m-a", deviceId: "mova-weight", day: "2026-12-02",
                          takenAt: 1_796_196_600, weightKg: 82.55, source: "manual"),
            BodyWeightRow(id: "m-b", deviceId: "mova-weight", day: "2026-12-02",
                          takenAt: 1_796_245_800, weightKg: 83.10, source: "manual",
                          note: "evening"),
            BodyWeightRow(id: "m-c", deviceId: "mova-weight", day: "2026-12-05",
                          takenAt: 1_796_453_700, weightKg: 81.20, source: "manual",
                          waterMark: .saltyOrParty),
        ]
        let entries = WeightSeries.mergeEntries(manual: manual, imported: importedDays)

        XCTAssertEqual(entries.map(\.id),
                       ["imported-2026-12-06", "m-c", "imported-2026-12-03", "m-b", "m-a",
                        "imported-2026-12-01"],
                       "newest first; both 12-02 weigh-ins listed; 12-02/12-05 imports suppressed")
        XCTAssertEqual(entries[1].waterMark, .saltyOrParty)
        XCTAssertTrue(entries[1].isEditable)
        XCTAssertFalse(entries[0].isEditable, "imported days are not MOVA-owned")
        XCTAssertNil(entries[0].takenAt, "the imported daily cell carries no instant")
        XCTAssertEqual(entries[3].note, "evening")
    }

    // MARK: - date(forDay:): noon-anchored, invalid days rejected

    func testDateForDayAnchorsNoonAndRejectsInvalid() {
        let noon = WeightSeries.date(forDay: "2026-12-11", in: zone)
        XCTAssertEqual(noon?.timeIntervalSince1970, 1_796_990_400,
                       "2026-12-11T12:00:00Z — never rolls to a neighbouring day")
        XCTAssertNil(WeightSeries.date(forDay: "2026-13-40", in: zone))
        XCTAssertNil(WeightSeries.date(forDay: "not-a-day", in: zone))
        XCTAssertNil(WeightSeries.date(forDay: "2026-02-30", in: zone),
                     "Calendar normalization must round-trip-reject like LocalDate.parse")
    }

    // MARK: - displayWeight tiers

    func testDisplayWeightTiers() {
        let reliable = WeightTrendSummary(latestKg: 81.0, latestAt: Date(), trendKg: 80.5,
                                          isTrendReliable: true, change7dKg: nil,
                                          change30dKg: nil, ratePerWeekKg: nil, readingCount: 9)
        XCTAssertEqual(WeightSeries.displayWeight(summary: reliable, profileWeightKg: 84).tier, .trend)

        let cold = WeightTrendSummary(latestKg: 81.0, latestAt: Date(), trendKg: 80.5,
                                      isTrendReliable: false, change7dKg: nil,
                                      change30dKg: nil, ratePerWeekKg: nil, readingCount: 2)
        XCTAssertEqual(WeightSeries.displayWeight(summary: cold, profileWeightKg: 84).tier, .measured)

        XCTAssertEqual(WeightSeries.displayWeight(summary: nil, profileWeightKg: 84).tier, .profile)
    }

    func testDisplayWeightRejectsGarbageBelowFloor() {
        let garbage = WeightTrendSummary(latestKg: 0.0, latestAt: Date(), trendKg: 5.0,
                                         isTrendReliable: true, change7dKg: nil,
                                         change30dKg: nil, ratePerWeekKg: nil, readingCount: 9)
        // trendKg 5 <= 10 floor and latestKg 0 <= 10 floor → profile tier.
        XCTAssertEqual(WeightSeries.displayWeight(summary: garbage, profileWeightKg: 84).tier, .profile)
    }
}
