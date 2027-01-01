import XCTest
@testable import Strand

@MainActor
final class HealthSyncRefreshCoordinatorTests: XCTestCase {
    func testRefrescaElRepositorioDespuesDeSincronizarHealthKit() async {
        var eventos: [String] = []

        await HealthSyncRefreshCoordinator.run(
            sync: { eventos.append("sync") },
            refresh: { eventos.append("refresh") }
        )

        XCTAssertEqual(eventos, ["sync", "refresh"])
    }

    // 036/FR-05 — the .active catch-up floor (AC-06). Before this, every foregrounding ran a full
    // ~30-day HealthKit read + write-back; the BLE foreground sync was already floored at 90 s.

    func testCatchUpDueWhenNeverSynced() {
        XCTAssertTrue(HealthSyncRefreshCoordinator.catchUpDue(
            lastSync: nil, pendingData: false, now: Date(), floor: 600))
    }

    func testCatchUpSkippedInsideTheFloor() {
        let now = Date()
        XCTAssertFalse(HealthSyncRefreshCoordinator.catchUpDue(
            lastSync: now.addingTimeInterval(-599), pendingData: false, now: now, floor: 600))
    }

    func testCatchUpRunsPastTheFloor() {
        let now = Date()
        XCTAssertTrue(HealthSyncRefreshCoordinator.catchUpDue(
            lastSync: now.addingTimeInterval(-601), pendingData: false, now: now, floor: 600))
    }

    /// A wake that found un-ingested samples must beat the floor — otherwise the foreground would
    /// floor-skip past data the observer stood down on.
    func testPendingDataBeatsTheFloor() {
        let now = Date()
        XCTAssertTrue(HealthSyncRefreshCoordinator.catchUpDue(
            lastSync: now.addingTimeInterval(-10), pendingData: true, now: now, floor: 600))
    }

    /// Wall clock moving backwards (NTP, manual date change) must not stall the catch-up forever —
    /// the same reasoning the observer-coalesce gate documents.
    func testBackwardsClockStillRuns() {
        let now = Date()
        XCTAssertTrue(HealthSyncRefreshCoordinator.catchUpDue(
            lastSync: now.addingTimeInterval(60), pendingData: false, now: now, floor: 600))
    }
}
