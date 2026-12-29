import XCTest
@testable import WhoopStore
@testable import StrandAnalytics

/// Mirrors `android/app/src/test/java/com/mova/notif/GuidanceNotificationPolicyTest.kt` —
/// the Kotlin literals are the oracle.
final class GuidanceNotificationPolicyTests: XCTestCase {
    private let zoneId = "UTC"
    private let now = ts("2026-12-14T08:30:00Z")

    private var week: GoalWeek { Goals.goalWeek(at: now, zoneId: zoneId) }
    private var enrolled: Int64 { week.startMs }

    private var night: DailyRecommendations.Night {
        DailyRecommendations.Night(
            sourceId: "source", wakeDay: "2026-12-14", startedAt: Int(week.startMs / 1000),
            endedAt: Int(now / 1000) - 3600, asleepMinutes: 420, needMinutes: 480, hrv: nil, restingHr: nil)
    }

    private var quiet: QuietHoursPolicy {
        QuietHoursPolicy(
            mode: .fixed,
            fixed: FixedQuietHours(start: 23 * 60, end: 9 * 60),
            sleep: PlannedSleepSchedule(
                sleepNeedMinutes: 480, windDownEnabled: false, phoneAlarmEnabled: false,
                phoneWakeDays: []) { _ in 390 })
    }

    func testGuidanceDefersUntilWakeAndRechecksOptInPermissionAndStableKeys() {
        let event = GuidanceNotificationPolicy.dailyGuidanceEvent(result: .sleepOpportunity(night), acceptedAt: now,
                                       now: now, in: zoneId)
        XCTAssertNotNil(event)
        let wake = ts("2026-12-14T09:00:00Z")
        XCTAssertEqual(.recheck(at: wake),
                       GuidanceNotificationPolicy.guidanceDelivery(event: event, enabledAndAllowed: true, optedInSince: enrolled,
                                        consumed: [], quietHours: quiet, now: now, in: zoneId))
        XCTAssertEqual(.post,
                       GuidanceNotificationPolicy.guidanceDelivery(event: event, enabledAndAllowed: true, optedInSince: enrolled,
                                        consumed: [], quietHours: quiet, now: wake, in: zoneId))
        XCTAssertEqual(.skip,
                       GuidanceNotificationPolicy.guidanceDelivery(event: event, enabledAndAllowed: false, optedInSince: enrolled,
                                        consumed: [], quietHours: quiet, now: wake, in: zoneId))
        XCTAssertEqual(.skip,
                       GuidanceNotificationPolicy.guidanceDelivery(event: event, enabledAndAllowed: true, optedInSince: now,
                                        consumed: [], quietHours: quiet, now: wake, in: zoneId))
        for key in event!.keys {
            XCTAssertEqual(.skip,
                           GuidanceNotificationPolicy.guidanceDelivery(event: event, enabledAndAllowed: true, optedInSince: enrolled,
                                            consumed: [key], quietHours: quiet, now: wake, in: zoneId))
        }
        XCTAssertEqual(.skip,
                       GuidanceNotificationPolicy.guidanceDelivery(event: event, enabledAndAllowed: true, optedInSince: enrolled,
                                        consumed: [], quietHours: quiet,
                                        now: ts("2026-12-14T13:00:00Z"), in: zoneId))
    }

    func testMissingStaleAndFutureGuidanceAreIneligible() {
        XCTAssertNil(GuidanceNotificationPolicy.dailyGuidanceEvent(result: .insufficient, acceptedAt: now, now: now, in: zoneId))
        XCTAssertNil(GuidanceNotificationPolicy.dailyGuidanceEvent(result: .noMatch, acceptedAt: now, now: now, in: zoneId))
        XCTAssertNil(GuidanceNotificationPolicy.dailyGuidanceEvent(result: .sleepOpportunity(night), acceptedAt: now,
                                        now: now + 86400 * 1000, in: zoneId))
        var futureNight = night
        futureNight = DailyRecommendations.Night(
            sourceId: night.sourceId, wakeDay: night.wakeDay, startedAt: night.startedAt,
            endedAt: Int(now / 1000) + 1, asleepMinutes: night.asleepMinutes, needMinutes: night.needMinutes,
            hrv: night.hrv, restingHr: night.restingHr)
        XCTAssertNil(GuidanceNotificationPolicy.dailyGuidanceEvent(result: .sleepOpportunity(futureNight), acceptedAt: now,
                                        now: now, in: zoneId))
    }

}

/// `Instant.parse` — ISO-8601 UTC, epoch milliseconds (Kotlin Instant precision).
private func ts(_ iso: String) -> Int64 {
    var comps = DateComponents()
    comps.year = Int(iso.prefix(4))!
    comps.month = Int(iso.dropFirst(5).prefix(2))!
    comps.day = Int(iso.dropFirst(8).prefix(2))!
    comps.hour = Int(iso.dropFirst(11).prefix(2))!
    comps.minute = Int(iso.dropFirst(14).prefix(2))!
    comps.second = Int(iso.dropFirst(17).prefix(2))!
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return Int64(calendar.date(from: comps)!.timeIntervalSince1970) * 1000
}
