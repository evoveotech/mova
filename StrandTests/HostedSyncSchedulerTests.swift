import XCTest
@testable import Strand

/// The hosted-sync cadence's due-check (`HostedSyncScheduler.isDue`) — the rule that keeps the
/// 30-minute timer, foreground catch-ups, background wakes and manual taps from stacking passes.
final class HostedSyncSchedulerTests: XCTestCase {

    func testNeverSyncedIsDue() {
        XCTAssertTrue(HostedSyncScheduler.isDue(lastSyncAt: nil))
    }

    func testRecentPassIsNotDue() {
        let now = Date()
        XCTAssertFalse(HostedSyncScheduler.isDue(
            lastSyncAt: now.addingTimeInterval(-10 * 60), now: now))
    }

    func testBoundaryIsDue() {
        let now = Date()
        XCTAssertTrue(HostedSyncScheduler.isDue(
            lastSyncAt: now.addingTimeInterval(-HostedSyncScheduler.interval), now: now))
    }

    func testOldPassIsDue() {
        let now = Date()
        XCTAssertTrue(HostedSyncScheduler.isDue(
            lastSyncAt: now.addingTimeInterval(-6 * 3600), now: now))
    }

    /// A manual "Sync now" just completed — the scheduler must reset the clock, not stack a
    /// second pass on top of it.
    func testManualSyncResetsTheClock() {
        let now = Date()
        XCTAssertFalse(HostedSyncScheduler.isDue(lastSyncAt: now, now: now))
    }

    /// The advertised cadence is pinned so a silent edit (e.g. back to 6h) fails loudly.
    func testCadenceIsThirtyMinutes() {
        XCTAssertEqual(HostedSyncScheduler.interval, 30 * 60)
    }
}
