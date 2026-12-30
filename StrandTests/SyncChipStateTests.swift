import XCTest
import Combine
@testable import Strand

/// #245: `SyncChipState.resolve` is the one place the sync status is decided, so a mistake here changes
/// what every consumer shows. Covers priority order (backfilling wins over a stale last-sync, which wins
/// over the 5/MG limited fallback) and the cold-start `.hidden` case.
///
/// The sole consumer is `DevicesView`'s status card, which wraps `agoText` in "Synced %@ ago" — so every
/// value the token can take must read correctly with a trailing "ago" (#1472). There is no bare-token
/// renderer on Apple; the Android twin's chip is the one place a bare token is shown.
@MainActor
final class SyncChipStateTests: XCTestCase {
    func testWritesDuringSuspendedRefreshProduceOnlyOneTrailingRead() async {
        let queue = HistoryRefreshQueue()
        var reads = 0, merged = 0
        await queue.run(onCoalesce: { XCTFail("first request must own the drain") }) {
            reads += 1
            if reads == 1 {
                for _ in 0..<5 {
                    await queue.run(onCoalesce: { merged += 1 }) { XCTFail("overlapping read") }
                }
            }
        }
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(merged, 5)
    }

    func testEmptyTailAndRestoredStatusDoNotInvalidateDashboard() {
        let live = LiveState()
        var changes = 0
        let token = live.bankedHistoryChanged.sink { changes += 1 }
        defer { token.cancel() }
        live.lastSyncedAt = 1
        live.backfilling = true
        live.historyDidChange()
        live.historyDidChange()
        XCTAssertEqual(changes, 0)
        live.backfilling = false
        for time in 3...8 {
            live.backfilling = true
            live.backfilling = false
            live.lastSyncedAt = Double(time)
        }
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(live.lastSyncedAt, 8)
        live.historyDidChange()
        XCTAssertEqual(changes, 2, "A late commit after disconnect must not wait for another offload")
    }

    func testBackfilling_isSyncingWithChunkCount() {
        let live = LiveState()
        live.backfilling = true
        live.syncChunksThisSession = 7
        XCTAssertEqual(SyncChipState.resolve(live: live), .syncing(chunks: 7, pagesBehind: nil))
    }

    func testLastSyncedAt_isSyncedWithAgeText() {
        let live = LiveState()
        live.lastSyncedAt = Date().timeIntervalSince1970 - 65
        XCTAssertEqual(SyncChipState.resolve(live: live), .synced(agoText: "1m"))
    }

    /// #1472 regression guard. The sub-minute token is wrapped by `DevicesView` in "Synced %@ ago" and
    /// "Strap history synced %@ ago", so it must compose with a trailing "ago". It used to be the word
    /// "now", which rendered the user-visible "Synced now ago" for the first minute after every sync;
    /// "<1m" is the fix and this pins it. Twin of the Android `lastSyncedUnderAMinute_usesSubMinuteToken`.
    func testLastSyncedUnderAMinute_usesSubMinuteToken() {
        let live = LiveState()
        live.lastSyncedAt = Date().timeIntervalSince1970 - 5
        XCTAssertEqual(SyncChipState.resolve(live: live), .synced(agoText: "<1m"))
    }

    func testHistorySyncLimited_withNoLastSync_isLimitedLive() {
        let live = LiveState()
        live.historySyncLimited = true
        XCTAssertEqual(SyncChipState.resolve(live: live), .limitedLive)
    }

    func testColdStart_noBackfillNoSyncNoLimited_isHidden() {
        let live = LiveState()
        XCTAssertEqual(SyncChipState.resolve(live: live), .hidden)
    }

    func testBackfilling_takesPriorityOverLastSyncedAt() {
        let live = LiveState()
        live.backfilling = true
        live.syncChunksThisSession = 2
        live.lastSyncedAt = Date().timeIntervalSince1970 - 5
        XCTAssertEqual(SyncChipState.resolve(live: live), .syncing(chunks: 2, pagesBehind: nil))
    }

    func testLastSyncedAt_takesPriorityOverHistorySyncLimited() {
        let live = LiveState()
        live.lastSyncedAt = Date().timeIntervalSince1970 - 5
        live.historySyncLimited = true
        if case .synced = SyncChipState.resolve(live: live) {
            // expected
        } else {
            XCTFail("A known last-sync should win over the limited fallback")
        }
    }

    // #689/#815: the connect-time backlog sample. Twin of the Android cases in `SyncChipStateTest`.

    @MainActor
    func testBackfillingWithBacklogCarriesThePagesFigure() {
        let live = LiveState()
        live.backfilling = true
        live.syncChunksThisSession = 3
        live.pagesBehindAtConnect = 120
        XCTAssertEqual(SyncChipState.resolve(live: live), .syncing(chunks: 3, pagesBehind: 120))
    }

    /// A zero backlog is dropped rather than rendered: "0 pages behind at connect" beside a running
    /// sync contradicts itself, and a zero sample gives a reader nothing to act on. The rule lives in
    /// `resolve` on both platforms so neither view layer decides it alone.
    @MainActor
    func testBackfillingWithZeroBacklogDropsTheDetail() {
        let live = LiveState()
        live.backfilling = true
        live.syncChunksThisSession = 3
        live.pagesBehindAtConnect = 0
        XCTAssertEqual(SyncChipState.resolve(live: live), .syncing(chunks: 3, pagesBehind: nil))
    }

    /// No reply yet this session, or a frame that did not decode.
    @MainActor
    func testBackfillingWithoutASampleIsUnchanged() {
        let live = LiveState()
        live.backfilling = true
        live.syncChunksThisSession = 3
        XCTAssertEqual(SyncChipState.resolve(live: live), .syncing(chunks: 3, pagesBehind: nil))
    }

    /// The backlog only qualifies an in-progress sync; a stale figure must not survive into `.synced`.
    @MainActor
    func testNotBackfillingIgnoresTheBacklog() {
        let live = LiveState()
        live.backfilling = false
        live.lastSyncedAt = Date().timeIntervalSince1970 - 65
        live.pagesBehindAtConnect = 120
        XCTAssertEqual(SyncChipState.resolve(live: live), .synced(agoText: "1m"))
    }
}
