import XCTest
import StrandAnalytics
@testable import Strand

/// Spec 030 AC-02: the `UserDefaults` twins of `GuidanceNotificationSettings` and
/// `DailyGuidanceJournal` (`GuidanceDeliveryStores.swift`) — same key names, same
/// comparison semantics as the Kotlin SharedPreferences stores. Each test runs on a
/// fresh suite so nothing touches the real "mova_guidance_*" stores.
final class GuidanceDeliveryStoreTests: XCTestCase {

    private func settings() throws -> GuidanceNotificationSettings {
        GuidanceNotificationSettings(prefs: try XCTUnwrap(UserDefaults(suiteName: "guidance-test-\(UUID().uuidString)")))
    }

    private func journal() throws -> DailyGuidanceJournal {
        DailyGuidanceJournal(prefs: try XCTUnwrap(UserDefaults(suiteName: "guidance-journal-\(UUID().uuidString)")))
    }

    private func wakeups() -> GuidanceWakeupStore {
        GuidanceWakeupStore(suiteName: "guidance-wake-\(UUID().uuidString)")
    }

    // MARK: - GuidanceNotificationSettings

    /// Kotlin `setOptedIn` — enable stamps epoch-ms, disable removes; the daily
    /// baseline is (re)written only when the state actually flips.
    func testOptInStampAndBaseline() throws {
        let s = try settings()
        XCTAssertNil(s.optedInAt(.dailyGuidance))
        s.setOptedIn(.dailyGuidance, enabled: true, nowMs: 1_766_000_000_000,
                     dailyBaseline: ["my-whoop|100"])
        XCTAssertEqual(1_766_000_000_000, s.optedInAt(.dailyGuidance))
        XCTAssertTrue(s.isDailyBaselineNight(.night(sourceId: "my-whoop", start: 100)))
        XCTAssertFalse(s.isDailyBaselineNight(.night(sourceId: "my-whoop", start: 200)))
        // A redundant enable keeps the stamp AND the baseline (Kotlin short-circuit).
        s.setOptedIn(.dailyGuidance, enabled: true, nowMs: 9_999_999_999_999, dailyBaseline: [])
        XCTAssertEqual(1_766_000_000_000, s.optedInAt(.dailyGuidance))
        XCTAssertTrue(s.isDailyBaselineNight(.night(sourceId: "my-whoop", start: 100)))
        s.setOptedIn(.dailyGuidance, enabled: false, nowMs: 2_000_000_000_000)
        XCTAssertNil(s.optedInAt(.dailyGuidance))
        XCTAssertFalse(s.isDailyBaselineNight(.night(sourceId: "my-whoop", start: 100)))
    }

    /// Kotlin `mode` (default FollowSleepSchedule) + `fixedHours` (absent / equal /
    /// out-of-range → nil; nil clears both keys).
    func testModeAndFixedHours() throws {
        let s = try settings()
        XCTAssertEqual(.followSleepSchedule, s.mode)
        XCTAssertNil(s.fixedHours)
        s.fixedHours = FixedQuietHours(start: 1380, end: 420)
        XCTAssertEqual(FixedQuietHours(start: 1380, end: 420), s.fixedHours)
        s.mode = .fixed
        XCTAssertEqual(.fixed, s.mode)
        s.fixedHours = nil
        XCTAssertNil(s.fixedHours)
    }

    /// Kotlin `quietHours(sleep)` — the policy snapshot the settings screen and the
    /// decision both read.
    func testQuietHoursSnapshot() throws {
        let s = try settings()
        s.mode = .fixed
        s.fixedHours = FixedQuietHours(start: 1380, end: 420)
        let policy = s.quietHours(sleep: PlannedSleepSchedule(
            sleepNeedMinutes: 480, windDownEnabled: false,
            phoneAlarmEnabled: false, phoneWakeDays: [], phoneWindowMinutes: 0,
            wakeMinuteFor: { _ in 390 }))
        XCTAssertEqual(.fixed, policy.mode)
        XCTAssertEqual(FixedQuietHours(start: 1380, end: 420), policy.fixed)
    }

    // MARK: - DailyGuidanceJournal

    /// Kotlin `consumed` / `reserve` — a claim on the day OR the night's source blocks
    /// a repost; `reserve` persists both stamps.
    func testReserveBlocksRepost() throws {
        let j = try journal()
        let day = GuidanceEventKey.day(CivilDate.fromEpochDay(21_000))
        let night = GuidanceEventKey.night(sourceId: "my-whoop", start: 1_700_000_000)
        XCTAssertFalse(j.consumed(day: day, night: night))
        XCTAssertTrue(j.reserve(day: day, night: night))
        XCTAssertTrue(j.consumed(day: day, night: night))
        XCTAssertFalse(j.reserve(day: day, night: night))
    }

    /// Kotlin `consumed` on either leg — the "date" stamp is a watermark (any earlier
    /// or equal day is consumed); on a later day only the per-source night stamp gates.
    func testConsumedOnEitherLeg() throws {
        let j = try journal()
        j.reserve(day: .day(CivilDate.fromEpochDay(21_000)),
                  night: .night(sourceId: "a", start: 100))
        XCTAssertTrue(j.consumed(day: .day(CivilDate.fromEpochDay(21_000)),
                                 night: .night(sourceId: "b", start: 999)))   // day watermark
        XCTAssertTrue(j.consumed(day: .day(CivilDate.fromEpochDay(19_999)),
                                 night: .night(sourceId: "a", start: 50)))    // watermark covers earlier days
        XCTAssertTrue(j.consumed(day: .day(CivilDate.fromEpochDay(21_001)),
                                 night: .night(sourceId: "a", start: 50)))    // night leg alone
        XCTAssertFalse(j.consumed(day: .day(CivilDate.fromEpochDay(21_001)),
                                  night: .night(sourceId: "a", start: 200)))  // neither leg
    }

    /// Kotlin `previousClaim` + `restoreUnposted` — a failed post hands the stamps
    /// back so the next run can still claim.
    func testRestoreUnpostedHandsClaimBack() throws {
        let j = try journal()
        let day = GuidanceEventKey.day(CivilDate.fromEpochDay(21_000))
        let night = GuidanceEventKey.night(sourceId: "my-whoop", start: 42)
        XCTAssertTrue(j.reserve(day: day, night: night))
        let prior = j.previousClaim(night: night)
        XCTAssertEqual(DailyGuidanceJournal.Claim(day: 21_000, night: 42), prior)
        XCTAssertTrue(j.restoreUnposted(night: night, previous: .init(day: Int64.min, night: Int64.min)))
        XCTAssertFalse(j.consumed(day: day, night: night))
        XCTAssertEqual(.init(day: Int64.min, night: Int64.min), j.previousClaim(night: night))
    }

    /// Kotlin `discardNight` — stamps the night consumed without touching the day
    /// watermark, and never moves a stamp backwards.
    func testDiscardNightKeepsDay() throws {
        let j = try journal()
        j.reserve(day: .day(CivilDate.fromEpochDay(21_000)),
                  night: .night(sourceId: "a", start: 100))
        j.discardNight(.night(sourceId: "a", start: 200))
        // The night stamp moved to 200 …
        XCTAssertTrue(j.consumed(day: .day(CivilDate.fromEpochDay(21_001)),
                                 night: .night(sourceId: "a", start: 150)))
        XCTAssertFalse(j.consumed(day: .day(CivilDate.fromEpochDay(21_001)),
                                  night: .night(sourceId: "a", start: 250)))
        // … but the day watermark did not move.
        XCTAssertFalse(j.consumed(day: .day(CivilDate.fromEpochDay(21_001)),
                                  night: .night(sourceId: "b", start: 999)))
        // A lower discard never moves the stamp backwards.
        j.discardNight(.night(sourceId: "a", start: 50))
        XCTAssertTrue(j.consumed(day: .day(CivilDate.fromEpochDay(21_001)),
                                 night: .night(sourceId: "a", start: 150)))
    }

    // MARK: - GuidanceWakeupStore

    /// Kotlin `GuidanceWakeup` store half — `schedule` stamps, `takeDue` consumes a
    /// past stamp once, `pending` restores the armed set across launch.
    func testWakeupStore() throws {
        let w = wakeups()
        XCTAssertFalse(w.takeDue(key: "daily", nowMs: 1_000))
        w.schedule(key: "daily", atMs: 2_000)
        XCTAssertEqual(["daily": 2_000], w.pending())
        XCTAssertFalse(w.takeDue(key: "daily", nowMs: 1_999))
        XCTAssertTrue(w.takeDue(key: "daily", nowMs: 2_000))
        XCTAssertFalse(w.takeDue(key: "daily", nowMs: 3_000))
        XCTAssertEqual([:], w.pending())
        w.schedule(key: "daily", atMs: 5_000)
        w.cancel(key: "daily")
        XCTAssertEqual([:], w.pending())
    }
}
