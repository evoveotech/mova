import XCTest
@testable import StrandAnalytics

/// Mirrors `android/app/src/test/java/com/mova/notif/GuidanceQuietHoursTest.kt` —
/// the Kotlin literals are the oracle.
final class GuidanceQuietHoursTests: XCTestCase {
    private let berlin = "Europe/Berlin"
    private let fixed = FixedQuietHours(start: 23 * 60, end: 7 * 60)

    private func policy(wind: Bool, alarm: Bool, fallback: FixedQuietHours? = nil) -> QuietHoursPolicy {
        QuietHoursPolicy(
            mode: .followSleepSchedule,
            fixed: fallback,
            sleep: PlannedSleepSchedule(
                sleepNeedMinutes: 480, windDownEnabled: wind, phoneAlarmEnabled: alarm,
                phoneWakeDays: [2], // Calendar.MONDAY
                wakeMinuteFor: { weekday in weekday == 2 ? 210 : 390 }))
    }

    func testMondayOverrideStartsSundayAndUsesExclusiveWakeBoundary() {
        let rules = policy(wind: true, alarm: false)
        let start = Self.ts("2026-12-13T18:30:00Z")
        let end = Self.ts("2026-12-14T02:30:00Z")
        let before = rules.resolve(now: start - 1, in: berlin)
        XCTAssertEqual(QuietInterval(start: start, end: end), before.interval)
        XCTAssertFalse(before.interval!.contains(start - 1))
        XCTAssertTrue(rules.resolve(now: start, in: berlin).interval!.contains(start))
        XCTAssertEqual(QuietInterval(start: start, end: end),
                       rules.resolve(now: Self.ts("2026-12-14T00:00:00Z"), in: berlin).interval)
        XCTAssertFalse(rules.resolve(now: end, in: berlin).interval!.contains(end))
    }

    func testPhoneWeekdaysUseFallbackOrPauseAndFixedModeWorksIndependently() {
        let tuesday = Self.ts("2026-12-15T02:00:00Z")
        XCTAssertEqual(QuietHoursSource.paused, policy(wind: false, alarm: true).resolve(now: tuesday, in: berlin).source)
        let follow = policy(wind: false, alarm: true, fallback: fixed)
        XCTAssertEqual(QuietHoursSource.fixedFallback, follow.resolve(now: tuesday, in: berlin).source)
        let monday = Self.ts("2026-12-14T02:00:00Z")
        XCTAssertEqual(QuietHoursSource.planned, follow.resolve(now: monday, in: berlin).source)
        XCTAssertEqual(QuietHoursSource.fixed,
                       QuietHoursPolicy(mode: .fixed, fixed: fixed, sleep: follow.sleep).resolve(now: monday, in: berlin).source)
        XCTAssertEqual(QuietHoursSource.paused, policy(wind: false, alarm: false).resolve(now: monday, in: berlin).source)
        XCTAssertEqual(QuietHoursSource.paused,
                       QuietHoursPolicy(mode: .fixed, fixed: FixedQuietHours(start: 12 * 60, end: 12 * 60),
                                        sleep: follow.sleep).resolve(now: monday, in: berlin).source)
    }

    func testScheduleAndZoneAreResolvedAgainUsingCurrentInputs() {
        let now = Self.ts("2026-12-13T19:00:00Z")
        let rules = policy(wind: true, alarm: false)
        XCTAssertTrue(rules.resolve(now: now, in: berlin).interval!.contains(now))
        let moved = QuietHoursPolicy(mode: rules.mode, fixed: rules.fixed,
                                     sleep: PlannedSleepSchedule(
                                        sleepNeedMinutes: rules.sleep.sleepNeedMinutes,
                                        windDownEnabled: rules.sleep.windDownEnabled,
                                        phoneAlarmEnabled: rules.sleep.phoneAlarmEnabled,
                                        phoneWakeDays: rules.sleep.phoneWakeDays,
                                        phoneWindowMinutes: rules.sleep.phoneWindowMinutes) { _ in 450 })
        XCTAssertFalse(moved.resolve(now: now, in: berlin).interval!.contains(now))
        XCTAssertFalse(rules.resolve(now: now, in: "UTC").interval!.contains(now))
    }

    func testOverlappingPlannedAndFallbackIntervalsHaveOnePreviewAcrossMidnight() {
        let rules = policy(wind: false, alarm: true,
                           fallback: FixedQuietHours(start: 18 * 60, end: 23 * 60))
        let plannedEnd = Self.ts("2026-12-14T02:30:00Z")
        let expected = QuietInterval(start: Self.ts("2026-12-13T17:00:00Z"), end: plannedEnd)
        for instant in ["2026-12-13T18:00:00Z", "2026-12-14T01:00:00Z"] {
            let effective = rules.resolve(now: Self.ts(instant), in: berlin)
            XCTAssertEqual(QuietHoursSource.plannedWithFixedFallback, effective.source)
            XCTAssertEqual(expected, effective.interval)
            XCTAssertEqual(plannedEnd, effective.recheckAt)
        }
    }

    func testPhoneOnlyUsesTheDeadlineWeekdayWhenTheWakeWindowStartsTheNightBefore() {
        let phone = PlannedSleepSchedule(
            sleepNeedMinutes: 480, windDownEnabled: false, phoneAlarmEnabled: true,
            phoneWakeDays: [2], phoneWindowMinutes: 30) { _ in 23 * 60 + 50 }
        let rules = QuietHoursPolicy(mode: .followSleepSchedule, fixed: nil, sleep: phone)
        let effective = rules.resolve(now: Self.ts("2026-12-13T21:00:00Z"), in: berlin)
        XCTAssertEqual(QuietHoursSource.planned, effective.source)
        XCTAssertEqual(
            QuietInterval(start: Self.ts("2026-12-13T14:50:00Z"), end: Self.ts("2026-12-13T22:50:00Z")),
            effective.interval)
    }

    func testSameDayFixedHoursCoverBothOccurrencesOfAnAmbiguousTime() {
        let rules = QuietHoursPolicy(
            mode: .fixed, fixed: FixedQuietHours(start: 2 * 60 + 15, end: 2 * 60 + 45),
            sleep: policy(wind: false, alarm: false).sleep)
        let now = Self.ts("2026-10-25T01:20:00Z")
        XCTAssertEqual(
            QuietInterval(start: Self.ts("2026-10-25T00:15:00Z"), end: Self.ts("2026-10-25T01:45:00Z")),
            rules.resolve(now: now, in: berlin).interval)
        let spring = Self.ts("2026-03-29T01:20:00Z")
        XCTAssertTrue(rules.resolve(now: spring, in: berlin).interval!.contains(spring))
    }

    /// `Instant.parse` — ISO-8601 UTC.
    private static func ts(_ iso: String) -> Int {
        var comps = DateComponents()
        comps.year = Int(iso.prefix(4))!
        comps.month = Int(iso.dropFirst(5).prefix(2))!
        comps.day = Int(iso.dropFirst(8).prefix(2))!
        comps.hour = Int(iso.dropFirst(11).prefix(2))!
        comps.minute = Int(iso.dropFirst(14).prefix(2))!
        comps.second = Int(iso.dropFirst(17).prefix(2))!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return Int(calendar.date(from: comps)!.timeIntervalSince1970)
    }
}
