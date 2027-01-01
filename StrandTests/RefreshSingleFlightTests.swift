import XCTest
import Foundation
import WhoopStore
@testable import Strand

/// 036/FR-06: `Repository.refresh()` single-flight + the commit-witnessed floor.
///
/// Cold launch fires 2–3 overlapping `refresh()` calls (AppModel init task + `RootTabView.task` +
/// the scenePhase tail) and every same-tab re-tap fires another; `refreshGen` only ordered the
/// publishing, so each caller paid the whole ~15–30 read set. Now concurrent callers join the
/// in-flight pass (widest window wins) and `refreshIfUnrefreshed` skips whenever no committed
/// write (`noteDataCommit`) landed since the last completed pass.
///
/// The DEBUG `loadFireCounts["refreshPass"]` tally counts real read passes, so these tests pin
/// the counts directly — a regression that lets two callers each run their own pass is visible
/// as a count of 2, not a timing flake.
@MainActor
final class RefreshSingleFlightTests: XCTestCase {

    private func makeRepo() async throws -> Repository {
        let store = try await WhoopStore.inMemory()
        try await store.upsertDevice(id: "my-whoop", mac: nil, name: "WHOOP")
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        return repo
    }

    /// AC-07's core: N concurrent refreshes share ONE read pass.
    func testConcurrentRefreshesJoinOnePass() async throws {
        let repo = try await makeRepo()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<3 { group.addTask { await repo.refresh() } }
        }
        XCTAssertEqual(repo.loadFireCounts["refreshPass"], 1,
                       "three concurrent refresh() calls must share one read pass")
    }

    /// A joiner asking for a narrower window is covered by the in-flight one — still one pass.
    func testNarrowerJoinerIsCoveredByWiderInFlight() async throws {
        let repo = try await makeRepo()
        async let wide: Void = repo.refresh(days: 4000)
        async let narrow: Void = repo.refresh(days: 120)
        _ = await (wide, narrow)
        XCTAssertEqual(repo.loadFireCounts["refreshPass"], 1,
                       "the 120-day caller must join the in-flight 4000-day pass")
    }

    /// The floor: a floored repeat with no intervening commit runs no pass at all.
    func testFlooredRepeatWithNoCommitRunsNoPass() async throws {
        let repo = try await makeRepo()
        await repo.refresh()
        await repo.refreshIfUnrefreshed()
        await repo.refreshIfUnrefreshed()
        XCTAssertEqual(repo.loadFireCounts["refreshPass"], 1,
                       "floored calls must skip while dataVersion is unmoved")
    }

    /// A committed write (what a pull/backfill/health-sync marks) re-arms the floored path —
    /// exactly once, then it floors again.
    func testCommitReArmsFlooredRefreshExactlyOnce() async throws {
        let repo = try await makeRepo()
        await repo.refresh()
        repo.noteDataCommit()
        await repo.refreshIfUnrefreshed()
        await repo.refreshIfUnrefreshed()
        XCTAssertEqual(repo.loadFireCounts["refreshPass"], 2,
                       "one commit must re-arm the floored caller once, not permanently")
    }

    /// Writers' unconditional path never floors: two sequential refresh() calls both run, even
    /// with no commit between (the read itself may observe externally-landed rows).
    func testUnconditionalRefreshNeverFloors() async throws {
        let repo = try await makeRepo()
        await repo.refresh()
        await repo.refresh()
        XCTAssertEqual(repo.loadFireCounts["refreshPass"], 2)
    }
}
