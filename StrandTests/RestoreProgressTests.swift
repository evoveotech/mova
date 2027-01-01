import XCTest
@testable import Strand

/// Spec-037 unit tests on the Swift twin: the shared drain snapshot
/// (begin/advance/finish round-trip) plus the phase classifier — the same case
/// table as Android's `RestoreProgressTest`, since identical inputs must
/// classify identically on both platforms.
final class RestoreProgressTests: XCTestCase {

    // MARK: - RestoreProgressStore

    private func freshStore() -> (RestoreProgressStore, UserDefaults) {
        let suite = UserDefaults(suiteName: "RestoreProgressTests-\(UUID().uuidString)")!
        return (RestoreProgressStore(defaults: suite), suite)
    }

    func testStoreBeginAdvanceFinishRoundTrip() {
        let (store, _) = freshStore()
        XCTAssertEqual(store.snapshot(), .empty)

        store.begin(expected: 1000)
        var s = store.snapshot()
        XCTAssertTrue(s.active)
        XCTAssertEqual(s.pulled, 0)
        XCTAssertEqual(s.expected, 1000)
        XCTAssertGreaterThan(s.updatedAt, 0)
        XCTAssertEqual(s.finishedAt, 0)

        store.advance(250)
        store.advance(250)
        s = store.snapshot()
        XCTAssertEqual(s.pulled, 500)

        store.finish(pulled: 500, errorCount: 2, firstError: "pull:hr_sample:HTTP 500")
        s = store.snapshot()
        XCTAssertFalse(s.active)
        XCTAssertEqual(s.lastPulled, 500)
        XCTAssertEqual(s.lastErrorCount, 2)
        XCTAssertEqual(s.lastError, "pull:hr_sample:HTTP 500")
        XCTAssertGreaterThan(s.finishedAt, 0)
        // The drained counts stay readable after finish — the UI may still show them.
        XCTAssertEqual(s.pulled, 500)
        XCTAssertEqual(s.expected, 1000)
    }

    func testStoreClearWipesEverything() {
        let (store, _) = freshStore()
        store.begin(expected: 10)
        store.advance(5)
        store.finish(pulled: 5, errorCount: 0, firstError: nil)
        store.clear()
        XCTAssertEqual(store.snapshot(), .empty)
    }

    // MARK: - Classifier (mirrored case table)

    private func classify(_ s: RestoreSnapshot,
                          now: TimeInterval = 10_000,
                          since: TimeInterval = 5_000) -> RestorePhase {
        RestoreProgressClassifier.classify(snapshot: s, now: now, since: since)
    }

    func testClassifierCaseTable() {
        // Idle: nothing ever ran.
        XCTAssertEqual(classify(.empty), .idle)

        // Running with a real expected → determinate.
        XCTAssertEqual(
            classify(RestoreSnapshot(active: true, pulled: 40, expected: 100, updatedAt: 9_990)),
            .running(pulled: 40, expected: 100))

        // Running with expected=0 → indeterminate (status fetch failed).
        XCTAssertEqual(
            classify(RestoreSnapshot(active: true, pulled: 7, expected: 0, updatedAt: 9_990)),
            .running(pulled: 7, expected: 0))

        // Stale active: a dead pass's flag must not pin the UI on running.
        XCTAssertEqual(
            classify(RestoreSnapshot(active: true, pulled: 7, expected: 100,
                                     updatedAt: 9_000)),
            .idle)

        // Done with rows: pass finished after the surface appeared.
        XCTAssertEqual(
            classify(RestoreSnapshot(finishedAt: 8_000, lastPulled: 1234, lastErrorCount: 0)),
            .done(pulled: 1234, errorCount: 0))

        // Done with partial errors — honest "N table errors" branch.
        XCTAssertEqual(
            classify(RestoreSnapshot(finishedAt: 8_000, lastPulled: 1234, lastErrorCount: 2)),
            .done(pulled: 1234, errorCount: 2))

        // Zero rows pulled, no errors → done(0,0): the "starts your history"
        // branch, NOT a failure.
        XCTAssertEqual(
            classify(RestoreSnapshot(finishedAt: 8_000, lastPulled: 0, lastErrorCount: 0)),
            .done(pulled: 0, errorCount: 0))

        // Zero rows pulled WITH errors → failed (server unreachable for the
        // whole drain).
        XCTAssertEqual(
            classify(RestoreSnapshot(finishedAt: 8_000, lastPulled: 0,
                                     lastErrorCount: 41, lastError: "pull:hr_sample:HTTP 503")),
            .failed(message: "pull:hr_sample:HTTP 503"))

        // A completion BEFORE the surface appeared is not this restore.
        XCTAssertEqual(
            classify(RestoreSnapshot(finishedAt: 4_000, lastPulled: 999, lastErrorCount: 0)),
            .idle)

        // Active outranks a stale finished record (retry running now).
        XCTAssertEqual(
            classify(RestoreSnapshot(active: true, pulled: 3, expected: 100,
                                     updatedAt: 9_990,
                                     finishedAt: 4_000, lastPulled: 0, lastErrorCount: 5)),
            .running(pulled: 3, expected: 100))
    }
}
