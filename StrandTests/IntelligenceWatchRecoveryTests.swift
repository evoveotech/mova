import XCTest
import WhoopStore
import WhoopProtocol
import StrandAnalytics
@testable import Strand

/// Pins the Apple-Watch recovery fold (M1 "Watch as a device"): a watch-only user has apple-health DAILY
/// aggregates (SDNN HRV + resting HR) but no raw stream, so the raw-HR scoring loop never scores their days
/// and the import leaves `recovery: nil`. `IntelligenceEngine.watchRecoveries(appleRows:strapRecoveryDays:)`
/// folds the TRAILING SDNN+RHR history into the cross-lane `WatchRecovery` engine and writes a recovery +
/// confidence onto each day — thin history scores provisionally against the population prior (marked
/// `.calibrating`) rather than returning nil, and the personal baseline takes over as nights accumulate.
/// Pure (no store) — the SAME logic `analyzeRecent` ships per day, tested directly like
/// `IntelligenceDaySourceTests`. WHOOP recovery still wins where both exist (the strap-day skip below).
final class IntelligenceWatchRecoveryTests: XCTestCase {

    /// Build a minimal apple-health daily row: only the fields the watch fold reads (day, avgHrv, restingHr)
    /// matter; everything else is the import's usual nils. `recovery: nil` is the state the import writes.
    private func appleRow(day: String, hrv: Double?, rhr: Int?) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil,
                    lightMin: nil, disturbances: nil, restingHr: rhr, avgHrv: hrv, recovery: nil,
                    strain: nil, exerciseCount: nil)
    }

    /// Ten consecutive apple-health days (avgHrv + restingHr populated, recovery nil). With ~10 nights the
    /// trailing baseline crosses the engine's minimum, so the LATEST day comes out scored — non-nil recovery
    /// and a non-calibrating confidence — which is the whole point of the fold for a watch-only user.
    func testTenAppleDaysGiveLatestDayANonCalibratingRecovery() {
        let rows = (1...10).map { i in
            appleRow(day: String(format: "2026-06-%02d", i), hrv: 45.0, rhr: 52)
        }
        let scored = IntelligenceEngine.watchRecoveries(appleRows: rows)

        XCTAssertEqual(scored.count, 10)
        let latest = scored.last!
        XCTAssertEqual(latest.day, "2026-06-10")
        XCTAssertNotNil(latest.recovery, "the latest day should be scored once enough history exists")
        XCTAssertNotEqual(latest.confidence, .calibrating,
                          "enough nights of SDNN baseline → past the calibrating gate")
    }

    /// The earliest days have too little trailing history for a personal baseline, so they score
    /// provisionally against the population prior — a real number, marked `.calibrating`.
    func testEarlyDaysScoreProvisionallyButStayCalibrating() {
        let rows = (1...10).map { i in
            appleRow(day: String(format: "2026-06-%02d", i), hrv: 45.0, rhr: 52)
        }
        let scored = IntelligenceEngine.watchRecoveries(appleRows: rows)

        // Day 1 has zero prior history; day 2 has one prior night — both prior-anchored, and the watch
        // lane's `minBaselineNights` (7) floor keeps confidence calibrating well past the strap's seed.
        XCTAssertNotNil(scored[0].recovery)
        XCTAssertEqual(scored[0].confidence, .calibrating)
        XCTAssertNotNil(scored[1].recovery)
        XCTAssertEqual(scored[1].confidence, .calibrating)
    }

    func testHealthRefreshReplacesInputsWithoutCountingTheSameDayTwice() throws {
        let rows = (1...8).map { appleRow(day: "day-\($0)", hrv: 45, rhr: 52) }
        let first = IntelligenceEngine.scoredWatchImport(incoming: rows, stored: [])
        let score = try XCTUnwrap(first.last?.recovery)
        XCTAssertNotNil(first[6].recovery)
        XCTAssertEqual(IntelligenceEngine.scoredWatchImport(incoming: rows, stored: first), first)
        XCTAssertNil(IntelligenceEngine.scoredWatchImport(incoming: rows, stored: first, preferredDays: ["day-8"]).last?.recovery)
        let changed = appleRow(day: "day-8", hrv: 58, rhr: 48)
        let refreshed = IntelligenceEngine.scoredWatchImport(incoming: [changed], stored: first)
        XCTAssertGreaterThan(try XCTUnwrap(refreshed.first?.recovery), score)
        let missing = appleRow(day: "day-8", hrv: nil, rhr: 52)
        XCTAssertNil(IntelligenceEngine.scoredWatchImport(incoming: [missing], stored: first)[0].recovery)
    }

    func testOneDaySyncKeepsHistoricalChargeInStore() async throws {
        let store = try await WhoopStore.inMemory()
        let source = "apple-health"
        let rows = (1...8).map { appleRow(day: "2026-12-0\($0)", hrv: 45, rhr: 52) }
        try await IntelligenceEngine.persistWatchImport(rows, store: store, source: source, strap: "my-whoop")
        let first = try await store.dailyMetrics(deviceId: source, from: rows[0].day, to: rows[7].day)
        XCTAssertNotNil(first.last?.recovery)
        try await IntelligenceEngine.persistWatchImport([rows[7]], store: store, source: source, strap: "my-whoop")
        let repeated = try await store.dailyMetrics(deviceId: source, from: rows[0].day, to: rows[7].day)
        XCTAssertEqual(first, repeated)
    }

    func testActivityOnlyDayShowsRecordedZeroRatherThanMissingOrEstimatedEffort() {
        let missing = TodayScoreEvidence(day: nil, activity: nil)
        let activity = AppleDaily(day: "2026-12-08", steps: 0, activeKcal: 247, basalKcal: nil,
                                  vo2max: nil, avgHr: 76, maxHr: nil, walkingHr: nil, weightKg: nil)
        let partial = TodayScoreEvidence(day: nil, activity: activity)
        XCTAssertNotEqual(partial.effort, missing.effort)
        XCTAssertTrue(partial.effort.contains("0"))
        XCTAssertEqual(partial.charge, missing.charge)
        XCTAssertEqual(partial.rest, missing.rest)
    }

    @MainActor
    func testWearableImportEvidenceIsSelectedDayOnlyAndDoesNotCreateAScore() async throws {
        let store = try await WhoopStore.inMemory()
        let row = appleRow(day: "2026-12-08", hrv: 45, rhr: nil)
        try await store.upsertDailyMetrics([row], deviceId: "garmin-import")
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        let selected = await repo.importedScoreEvidence(day: row.day)
        let tomorrow = await repo.importedScoreEvidence(day: "2026-12-09")
        XCTAssertEqual(selected, [row])
        XCTAssertTrue(tomorrow.isEmpty)
        XCTAssertNotEqual(TodayScoreEvidence(day: nil, activity: nil, imports: selected).charge,
                          TodayScoreEvidence(day: nil, activity: nil).charge)
        XCTAssertNil(selected.first?.recovery)
    }

    /// A day a strap already scored is SKIPPED, so WHOOP/computed recovery keeps winning (the source
    /// precedence prefers the strap; the watch fold never overwrites it with a lower-density number).
    func testStrapScoredDayIsSkipped() {
        let rows = (1...10).map { i in
            appleRow(day: String(format: "2026-06-%02d", i), hrv: 45.0, rhr: 52)
        }
        let strapDay = "2026-06-10"
        let scored = IntelligenceEngine.watchRecoveries(appleRows: rows, strapRecoveryDays: [strapDay])

        XCTAssertEqual(scored.count, 9, "the strap-owned day is not watch-scored")
        XCTAssertFalse(scored.contains { $0.day == strapDay })
    }

    /// The fold tolerates an out-of-order input (it sorts chronologically), so a later day still sees the
    /// full trailing baseline regardless of how the rows arrived from the store.
    func testUnorderedInputIsSortedBeforeFolding() {
        let ordered = (1...10).map { i in
            appleRow(day: String(format: "2026-06-%02d", i), hrv: 45.0, rhr: 52)
        }
        let scored = IntelligenceEngine.watchRecoveries(appleRows: ordered.shuffled())

        XCTAssertEqual(scored.map { $0.day }, ordered.map { $0.day })
        XCTAssertNotNil(scored.last!.recovery)
    }

    /// #823: the SAME source-only fold the wearable-import (Oura/Fitbit/Garmin/Health Connect) lane now uses
    /// to score Charge for an import-only day. The rows are import DailyMetric rows (HRV + RHR, recovery nil);
    /// with enough trailing history the latest import-only day comes out with a real Charge, so an
    /// imported-only user no longer sees a permanently blank ring. This is the engine the IntelligenceEngine
    /// wearable fold runs per source under `Repository.wearableImportSources`.
    func testImportOnlyDaysGetScoredCharge() {
        let importRows = (1...10).map { i in
            appleRow(day: String(format: "2026-06-%02d", i), hrv: 50.0, rhr: 50)
        }
        let scored = IntelligenceEngine.watchRecoveries(appleRows: importRows)
        let latest = scored.last!
        XCTAssertEqual(latest.day, "2026-06-10")
        XCTAssertNotNil(latest.recovery, "an import-only day with enough history must score a Charge (#823)")
        XCTAssertNotEqual(latest.confidence, .calibrating)
    }

    /// Imported measured HR can produce Effort on its own. The sparse acceptance is the same
    /// StrainScorer gate a direct strap uses; a few isolated samples stay nil rather than becoming an
    /// estimate from steps or calories.
    func testImportedEffortUsesMeasuredHeartRateOnly() throws {
        let day = "2026-12-08"
        let bounds = try XCTUnwrap(IntelligenceEngine.dayBounds(day, offsetSec: 0))
        let sustained = stride(from: bounds.start, to: bounds.start + 1_800, by: 60)
            .map { HRSample(ts: $0, bpm: 135) }
        XCTAssertNotNil(IntelligenceEngine.importedEffort(samples: sustained, day: day, tzOffset: 0,
                                                          maxHR: nil, restingHR: 52, sex: "male",
                                                          method: .edwards))
        let isolated = stride(from: bounds.start, to: bounds.start + 300, by: 60)
            .map { HRSample(ts: $0, bpm: 135) }
        XCTAssertNil(IntelligenceEngine.importedEffort(samples: isolated, day: day, tzOffset: 0,
                                                       maxHR: nil, restingHR: 52, sex: "male",
                                                       method: .edwards))
    }

    /// Imported Effort reads the LOCAL day window, matching the Android twin: samples that fall in
    /// yesterday's UTC-only window do not leak into today's score at a non-zero offset.
    func testImportedEffortHonoursTheLocalDayWindow() throws {
        let day = "2026-12-08"
        let offset = 5_400  // UTC+01:30: local midnight is 22:30 the previous UTC day.
        let bounds = try XCTUnwrap(IntelligenceEngine.dayBounds(day, offsetSec: offset))
        let inside = stride(from: bounds.start, to: bounds.start + 1_800, by: 60)
            .map { HRSample(ts: $0, bpm: 135) }
        XCTAssertNotNil(IntelligenceEngine.importedEffort(samples: inside, day: day, tzOffset: offset,
                                                          maxHR: nil, restingHR: 52, sex: "male",
                                                          method: .edwards))
        let utcOnly = stride(from: bounds.start - 1_800, to: bounds.start, by: 60)
            .map { HRSample(ts: $0, bpm: 135) }
        XCTAssertNil(IntelligenceEngine.importedEffort(samples: utcOnly, day: day, tzOffset: offset,
                                                       maxHR: nil, restingHR: 52, sex: "male",
                                                       method: .edwards))
    }

    /// Same-source scan/aggregate merging fills only missing cells. A richer scan value is never
    /// overwritten by the daily aggregate, while the aggregate can supply the HRV/efficiency input the
    /// raw scan could not see. This is what lets one Apple/Health-Connect day carry Rest, Charge and
    /// Effort without becoming two duplicate rows.
    func testSameSourceMergeFillsOnlyMissingMeasurements() {
        let scan = DailyMetric(day: "2026-12-08", totalSleepMin: 410, efficiency: nil,
                               deepMin: nil, remMin: nil, lightMin: nil, disturbances: nil,
                               restingHr: nil, avgHrv: nil, recovery: nil, strain: 8.0,
                               exerciseCount: nil)
        let aggregate = DailyMetric(day: "2026-12-08", totalSleepMin: 420, efficiency: 0.8,
                                    deepMin: 80, remMin: 90, lightMin: 250, disturbances: nil,
                                    restingHr: 52, avgHrv: 55, recovery: 74, strain: 9.0,
                                    exerciseCount: nil, steps: 5_000)
        let merged = scan.fillingMissingMeasurements(from: aggregate)
        XCTAssertEqual(merged.totalSleepMin, 410)
        XCTAssertEqual(merged.efficiency, 0.8)
        XCTAssertEqual(merged.restingHr, 52)
        XCTAssertEqual(merged.avgHrv, 55)
        XCTAssertEqual(merged.recovery, 74)
        XCTAssertEqual(merged.strain, 8.0, "the scan's existing Effort wins over the aggregate row")
        XCTAssertEqual(merged.steps, 5_000)
    }

    /// Imported sleep efficiency uses measured in-bed/awake evidence and never defaults a missing
    /// denominator to a perfect 100%.
    func testMeasuredSleepEfficiencyRequiresAMeasuredDenominator() {
        XCTAssertEqual(WearableImporter.measuredSleepEfficiency(asleepMin: 400, inBedMin: 500, awakeMin: nil) ?? 0, 0.8, accuracy: 1e-9)
        XCTAssertEqual(WearableImporter.measuredSleepEfficiency(asleepMin: 400, inBedMin: nil, awakeMin: 100) ?? 0, 0.8, accuracy: 1e-9)
        XCTAssertNil(WearableImporter.measuredSleepEfficiency(asleepMin: 400, inBedMin: nil, awakeMin: nil))
        XCTAssertNil(WearableImporter.measuredSleepEfficiency(asleepMin: 400, inBedMin: nil, awakeMin: 0))
    }

    /// #823 honesty: a sparse import (only a couple of days) scores PROVISIONALLY against the population
    /// prior — a real number, not a blank — but every day reports `.calibrating` so the provisional
    /// estimate is never shown as trusted. Kotlin twin: `sparseImportScoresProvisionallyNeverSilently`.
    func testSparseImportScoresProvisionallyNeverSilently() {
        let importRows = (1...3).map { i in
            appleRow(day: String(format: "2026-06-%02d", i), hrv: 50.0, rhr: 50)
        }
        let scored = IntelligenceEngine.watchRecoveries(appleRows: importRows)
        XCTAssertTrue(scored.allSatisfy { $0.recovery != nil })
        XCTAssertTrue(scored.allSatisfy { $0.confidence == .calibrating })
    }
}
