import XCTest
@testable import StrandAnalytics

/// Mirrors `DailyRecommendationsTest` (spec 019's oracle, ported for spec 029).
/// The Kotlin fixtures use `Instant.parse("2026-12-11T12:00:00Z")` = 1796990400,
/// `LocalDate.parse("2026-12-11")`, `ZoneOffset.UTC`.
final class DailyRecommendationsTests: XCTestCase {

    private let zone = TimeZone(identifier: "UTC")!
    private let day = "2026-12-11"
    private let now = 1_796_990_400
    private var night: DailyRecommendations.Night {
        .init(sourceId: "whoop", wakeDay: day,
              startedAt: now - 43_200, endedAt: now - 14_400,
              asleepMinutes: 400, needMinutes: 480, hrv: 32, restingHr: 72)
    }
    private var baseline: [DailyRecommendations.Night] {
        (1...14).map { offset in
            .init(sourceId: "whoop", wakeDay: minus(day, offset),
                  startedAt: night.startedAt - offset * 86_400,
                  endedAt: night.endedAt - offset * 86_400,
                  asleepMinutes: 400, needMinutes: 480,
                  hrv: 60 + Double(offset % 3), restingHr: 50 + offset % 3)
        }
    }

    private func evaluate(_ rows: [DailyRecommendations.Night]) -> DailyRecommendations.Result {
        DailyRecommendations.evaluate(asOf: now, zone: zone, guidanceDay: day, observations: rows)
    }

    private func minus(_ day: String, _ n: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var c = DateComponents()
        c.year = Int(day.prefix(4)); c.month = Int(day.dropFirst(5).prefix(2)); c.day = Int(day.suffix(2))
        let shifted = calendar.date(byAdding: .day, value: -n, to: calendar.date(from: c)!)!
        let out = calendar.dateComponents([.year, .month, .day], from: shifted)
        return String(format: "%04d-%02d-%02d", out.year!, out.month!, out.day!)
    }

    func testSleepWinsOverEligibleActivityAndIsDeterministic() {
        let records = baseline + [night]
        XCTAssertEqual(evaluate(records), .sleepOpportunity(night))
        for _ in 0..<5 {
            XCTAssertEqual(evaluate(records), evaluate(records.reversed() + [night]))
        }
    }

    func testActivityUsesSameSourcePersonalBaseline() {
        var current = night
        current = .init(sourceId: current.sourceId, wakeDay: current.wakeDay,
                        startedAt: current.startedAt, endedAt: current.endedAt,
                        asleepMinutes: 480, needMinutes: current.needMinutes,
                        hrv: current.hrv, restingHr: current.restingHr)
        let result = evaluate(baseline + [current])
        guard case .activityCheckIn = result else {
            return XCTFail("expected activityCheckIn, got \(result)")
        }
        XCTAssertEqual(result, evaluate((baseline + [current]).reversed()))
        let foreign = baseline.map {
            DailyRecommendations.Night(sourceId: "other", wakeDay: $0.wakeDay,
                                       startedAt: $0.startedAt, endedAt: $0.endedAt,
                                       asleepMinutes: $0.asleepMinutes, needMinutes: $0.needMinutes,
                                       hrv: $0.hrv, restingHr: $0.restingHr)
        }
        XCTAssertEqual(evaluate(foreign + [current]), .insufficient)
    }

    func testMissingStaleFutureAndConflictingCyclesAreUnavailable() {
        XCTAssertEqual(evaluate([]), .insufficient)
        XCTAssertEqual(evaluate(baseline), .insufficient)
        var future = night
        future = .init(sourceId: future.sourceId, wakeDay: future.wakeDay,
                       startedAt: future.startedAt, endedAt: now + 1,
                       asleepMinutes: future.asleepMinutes, needMinutes: future.needMinutes,
                       hrv: future.hrv, restingHr: future.restingHr)
        XCTAssertEqual(evaluate([future]), .insufficient)
        let conflicting = DailyRecommendations.Night(
            sourceId: night.sourceId, wakeDay: night.wakeDay,
            startedAt: night.startedAt, endedAt: night.endedAt,
            asleepMinutes: night.asleepMinutes, needMinutes: 420,
            hrv: night.hrv, restingHr: night.restingHr)
        XCTAssertEqual(evaluate([night, conflicting]), .insufficient)
        let noNeed = DailyRecommendations.Night(
            sourceId: night.sourceId, wakeDay: night.wakeDay,
            startedAt: night.startedAt, endedAt: night.endedAt,
            asleepMinutes: night.asleepMinutes, needMinutes: nil,
            hrv: night.hrv, restingHr: night.restingHr)
        XCTAssertEqual(evaluate([noNeed]), .insufficient)
    }

    func testOpposingVitalsAndEqualDisplayedSleepResolveWithoutGuidance() {
        let current = DailyRecommendations.Night(
            sourceId: night.sourceId, wakeDay: night.wakeDay,
            startedAt: night.startedAt, endedAt: night.endedAt,
            asleepMinutes: 479.8, needMinutes: night.needMinutes,
            hrv: 100, restingHr: night.restingHr)
        XCTAssertEqual(evaluate(baseline + [current]), .noMatch)
    }

    func testImpossibleAsleepDurationAndVitalsAreUnavailable() {
        let malformed = DailyRecommendations.Night(
            sourceId: night.sourceId, wakeDay: night.wakeDay,
            startedAt: night.startedAt, endedAt: night.endedAt,
            asleepMinutes: 500, needMinutes: 540,
            hrv: 0.1, restingHr: 900)
        XCTAssertEqual(evaluate(baseline + [malformed]), .insufficient)
    }
}
