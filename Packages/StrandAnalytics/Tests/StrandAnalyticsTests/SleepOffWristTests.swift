import XCTest
@testable import StrandAnalytics
import WhoopProtocol

/// Off-wrist sleep rejection (#500): a strap sitting on a desk is perfectly still and emits no live HR,
/// which the detector otherwise reads as a resting dip and accepts as "sleep". `analyzeDay` now drops a
/// detected session that is mostly covered by WRIST_OFF time, and `offWristIntervals` pairs the strap's
/// WRIST_OFF/WRIST_ON events into those intervals.
final class SleepOffWristTests: XCTestCase {

    private func ev(_ ts: Int, _ kind: String) -> WhoopEvent { WhoopEvent(ts: ts, kind: kind, payload: [:]) }

    // MARK: - offWristIntervals pairing

    func testPairsOffToOn() {
        let xs = AnalyticsEngine.offWristIntervals(
            events: [ev(100, "WRIST_OFF(10)"), ev(250, "WRIST_ON(9)")], windowEnd: 1000)
        XCTAssertEqual(xs.count, 1)
        XCTAssertEqual(xs[0].start, 100); XCTAssertEqual(xs[0].end, 250)
    }

    func testStillOffAtWindowEndClosesAtWindowEnd() {
        let xs = AnalyticsEngine.offWristIntervals(events: [ev(500, "WRIST_OFF(10)")], windowEnd: 900)
        XCTAssertEqual(xs.count, 1)
        XCTAssertEqual(xs[0].start, 500); XCTAssertEqual(xs[0].end, 900)
    }

    func testUnsortedAndRepeatedEventsCoalesce() {
        // Out of order + a duplicate OFF before the ON; should yield one [100,300) interval.
        let xs = AnalyticsEngine.offWristIntervals(
            events: [ev(300, "WRIST_ON(9)"), ev(100, "WRIST_OFF(10)"), ev(150, "WRIST_OFF(10)")],
            windowEnd: 1000)
        XCTAssertEqual(xs.count, 1)
        XCTAssertEqual(xs[0].start, 100); XCTAssertEqual(xs[0].end, 300)
    }

    func testNoWristEventsYieldsNoIntervals() {
        XCTAssertTrue(AnalyticsEngine.offWristIntervals(
            events: [ev(100, "BATTERY_LEVEL(3)"), ev(200, "DOUBLE_TAP(5)")], windowEnd: 1000).isEmpty)
    }

    // MARK: - analyzeDay off-wrist rejection

    /// Still, low-HR night ending 06:00 UTC on `endDay` — detectSleep finds one session here.
    private func night(endDay: String, hours: Int) -> (start: Int, end: Int,
                                                       hr: [HRSample], rr: [RRInterval],
                                                       gravity: [GravitySample]) {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX"); fmt.timeZone = TimeZone(identifier: "UTC")
        fmt.dateFormat = "yyyy-MM-dd"
        let end = Int(fmt.date(from: endDay)!.timeIntervalSince1970) + 6 * 3600
        let start = end - hours * 3600
        var hr: [HRSample] = [], grav: [GravitySample] = [], rr: [RRInterval] = []
        for t in start..<end { hr.append(HRSample(ts: t, bpm: 50)); grav.append(GravitySample(ts: t, x: 0, y: 0, z: 1)) }
        var toggle = false
        for t in stride(from: start, to: end, by: 2) { rr.append(RRInterval(ts: t, rrMs: toggle ? 1205 : 1195)); toggle.toggle() }
        return (start, end, hr, rr, grav)
    }

    /// Faithful #500 reproduction: a strap on a desk DURING THE DAY — perfectly still gravity plus the
    /// sparse low HR that BLE reconnect-flapping produces off-wrist — is wrongly detected as sleep. The
    /// off-wrist filter must reject it. (Verified against the real SleepStager: dense or absent HR does
    /// NOT trigger it; the sparse-flapping pattern does, and the session ends at the ~18:00 window edge.)
    func testDaytimeOffWristFalseSleepIsRejected() {
        let day = "2026-06-10"
        let h = 3600, base = 1_749_513_600                 // 2026-06-10 00:00 UTC
        let mornStart = base + 9 * h, offAt = base + 11 * h, end = base + 18 * h
        var hr: [HRSample] = [], grav: [GravitySample] = []
        for t in mornStart..<offAt {                       // worn, awake morning
            hr.append(HRSample(ts: t, bpm: 68))
            grav.append(GravitySample(ts: t, x: Double(t % 2) * 0.4, y: 0, z: 1))
        }
        for t in offAt..<end {                             // off-wrist desk: still + sparse flapping reads
            grav.append(GravitySample(ts: t, x: 0, y: 0, z: 1))
            if (t - offAt) % 180 == 0 { hr.append(HRSample(ts: t, bpm: 45)) }
        }
        // Reproduce the bug: with no wear info, the false daytime session is produced.
        let bug = AnalyticsEngine.analyzeDay(day: day, hr: hr, gravity: grav, profile: UserProfile(age: 30))
        XCTAssertGreaterThan(bug.sleepSessions.count, 0, "expected the unfixed false daytime session (#500)")
        // Fixed: with the WRIST_OFF interval over the desk period, it is rejected.
        let fixed = AnalyticsEngine.analyzeDay(day: day, hr: hr, gravity: grav,
                                               profile: UserProfile(age: 30),
                                               offWrist: [(start: offAt, end: end)])
        XCTAssertEqual(fixed.sleepSessions.count, 0)
        XCTAssertTrue(fixed.cachedSleep.isEmpty)
    }

    func testBaselineNightProducesSession() {   // sanity: without off-wrist, the night is sleep
        let day = "2021-06-15"; let n = night(endDay: day, hours: 7)
        let r = AnalyticsEngine.analyzeDay(day: day, hr: n.hr, rr: n.rr, gravity: n.gravity,
                                           profile: UserProfile(age: 30))
        XCTAssertEqual(r.sleepSessions.count, 1)
        XCTAssertFalse(r.cachedSleep.isEmpty)
    }

    func testFullyOffWristNightIsDropped() {
        let day = "2021-06-15"; let n = night(endDay: day, hours: 7)
        // Strap off for the whole window → the "sleep" is a strap on a desk, not the wearer.
        let r = AnalyticsEngine.analyzeDay(day: day, hr: n.hr, rr: n.rr, gravity: n.gravity,
                                           profile: UserProfile(age: 30),
                                           offWrist: [(start: n.start, end: n.end)])
        XCTAssertEqual(r.sleepSessions.count, 0)
        XCTAssertTrue(r.cachedSleep.isEmpty)
        XCTAssertNil(r.daily.totalSleepMin)
    }

    func testBrieflyOffWristNightSurvives() {
        let day = "2021-06-15"; let n = night(endDay: day, hours: 7)
        // Strap removed only for the last 5 min (e.g. just after waking) → tiny overlap, keep the night.
        let r = AnalyticsEngine.analyzeDay(day: day, hr: n.hr, rr: n.rr, gravity: n.gravity,
                                           profile: UserProfile(age: 30),
                                           offWrist: [(start: n.end - 300, end: n.end + 3600)])
        XCTAssertEqual(r.sleepSessions.count, 1)
        XCTAssertFalse(r.cachedSleep.isEmpty)
    }

    func testEmptyOffWristMatchesNoArgument() {   // regression: the default path is unchanged
        let day = "2021-06-15"; let n = night(endDay: day, hours: 7)
        let base = AnalyticsEngine.analyzeDay(day: day, hr: n.hr, rr: n.rr, gravity: n.gravity,
                                              profile: UserProfile(age: 30))
        let withEmpty = AnalyticsEngine.analyzeDay(day: day, hr: n.hr, rr: n.rr, gravity: n.gravity,
                                                   profile: UserProfile(age: 30), offWrist: [])
        XCTAssertEqual(base.sleepSessions.count, withEmpty.sleepSessions.count)
        XCTAssertEqual(base.cachedSleep.count, withEmpty.cachedSleep.count)
    }
}
