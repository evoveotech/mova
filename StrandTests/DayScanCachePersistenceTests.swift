import XCTest
import StrandAnalytics
import WhoopStore
@testable import Strand

/// Pins the persisted form of `analyzeRecent`'s per-day reuse cache (#1005 follow-up): the cache that
/// stops a relaunch paying a full 21-night scan (measured 163 s on-device) must round-trip a `DayScan`
/// losslessly and refuse anything it cannot prove is its own format. A decode failure is an empty
/// cache by design — the per-day fingerprint still gates every reuse, so a bad payload can only ever
/// cost a re-score, never a wrong score.
final class DayScanCachePersistenceTests: XCTestCase {

    private func fixture(day: String, hrv: Double) -> IntelligenceEngine.DayScan {
        let daily = DailyMetric(day: day, totalSleepMin: 400, efficiency: 0.9, deepMin: 90,
                                remMin: 100, lightMin: 210, disturbances: 3, restingHr: 50,
                                avgHrv: hrv, recovery: 80, strain: 60, exerciseCount: 1)
        let session = SleepSession(start: 100, end: 400, efficiency: 0.9,
                                   stages: [StageSegment(start: 100, end: 200, stage: "light"),
                                            StageSegment(start: 200, end: 400, stage: "deep")],
                                   restingHR: 50, avgHRV: hrv, hrOnly: false)
        let result = AnalyticsEngine.DayResult(
            daily: daily, sleepSessions: [session], cachedSleep: [],
            workouts: [ExerciseSession(start: 500, end: 900, avgHR: 120, peakHR: 150, strain: 9.5,
                                       durationS: 400, zoneTimePct: [1: 0.5], avgHRRPct: nil,
                                       hrmax: nil, hrmaxSource: "none", caloriesKcal: nil,
                                       caloriesKJ: nil, hrCoveragePct: nil)],
            recovery: 80, strain: 60, nightlySkinTempC: 33.1,
            sessionMotionByStart: [100: [0.1, 0.2]], sessionSleepStateByStart: [100: [2, 2]],
            chargeDrivers: [ChargeDriver(label: "HRV", deltaPoints: 3, valueText: "88 ms",
                                         baselineText: "80 ms", verdict: "above")],
            skinTempRelative: SkinTempRelative(deviationC: 0.2, tier: .typical),
            detectionFunnel: WorkoutDetector.DetectionFunnel(),
            stepTicks: 4200, mainNightBlocks: [SleepStageTotals.NightBlock(start: 100, end: 400)])
        return IntelligenceEngine.DayScan(
            result: result, rhrLine: "rhr", rhrBinLine: nil, respLine: "resp",
            readOwner: "my-whoop", hrRows: 1234, hrvDiag: "hrv diag", spo2Candidate: 96,
            hrvOverCounted: false, primarySessionRHR: 51.0,
            primarySessionRHRCoverage: PrimarySessionRestingHR.Coverage(validSamples: 42,
                                                                      durationSec: 7200))
    }

    func testAPersistedCacheRoundTripsItsScans() throws {
        let file = IntelligenceEngine.DayScanCacheFile(
            version: IntelligenceEngine.DayScanCacheFile.version, configSig: "sig|one",
            entries: [
                "2026-12-29": .init(key: "k1", scan: fixture(day: "2026-12-29", hrv: 88)),
                "2026-12-30": .init(key: "k2", scan: fixture(day: "2026-12-30", hrv: 91)),
            ])
        let data = try XCTUnwrap(file.encoded())
        let back = try XCTUnwrap(IntelligenceEngine.DayScanCacheFile.decode(data))
        XCTAssertEqual(back.configSig, "sig|one")
        XCTAssertEqual(back.entries.count, 2)
        let e = try XCTUnwrap(back.entries["2026-12-30"])
        XCTAssertEqual(e.key, "k2")
        XCTAssertEqual(e.scan.readOwner, "my-whoop")
        XCTAssertEqual(e.scan.hrRows, 1234)
        XCTAssertEqual(e.scan.result.daily.day, "2026-12-30")
        XCTAssertEqual(e.scan.result.daily.avgHrv, 91)
        XCTAssertEqual(e.scan.result.sleepSessions.first?.stages.count, 2)
        XCTAssertEqual(e.scan.result.workouts.first?.peakHR, 150)
        XCTAssertEqual(e.scan.result.sessionMotionByStart[100], [0.1, 0.2])
        XCTAssertEqual(e.scan.primarySessionRHRCoverage?.validSamples, 42)
    }

    func testAWrongVersionNeverDecodes() throws {
        var file = IntelligenceEngine.DayScanCacheFile(
            version: IntelligenceEngine.DayScanCacheFile.version + 1, configSig: "s", entries: [:])
        file.version = 99
        let data = try XCTUnwrap(file.encoded())
        XCTAssertNil(IntelligenceEngine.DayScanCacheFile.decode(data))
    }

    func testATruncatedOrForeignPayloadNeverDecodes() {
        XCTAssertNil(IntelligenceEngine.DayScanCacheFile.decode(Data()))
        XCTAssertNil(IntelligenceEngine.DayScanCacheFile.decode(Data("{\"version\":1".utf8)))
        XCTAssertNil(IntelligenceEngine.DayScanCacheFile.decode(Data("not json".utf8)))
    }
}
