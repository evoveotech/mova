import XCTest
import StrandAnalytics
@testable import Strand

/// Spec 029 AC-04: `RecommendationSnapshot` — the device-private evidence document.
/// Mirrors the Kotlin `RecommendationSnapshot` semantics: atomic JSON round-trip,
/// newest-first MAX_NIGHTS trim, revision-guarded writes, clear→replace ordering,
/// fail-closed document parse.
final class RecommendationSnapshotTests: XCTestCase {

    private var file: URL!

    override func setUp() {
        super.setUp()
        file = FileManager.default.temporaryDirectory
            .appendingPathComponent("rec-snap-\(UUID().uuidString).json")
        RecommendationSnapshot.testFileURL = file
    }

    override func tearDown() {
        RecommendationSnapshot.clear()
        RecommendationSnapshot.testFileURL = nil
        try? FileManager.default.removeItem(at: file)
        super.tearDown()
    }

    private func night(_ wakeDay: String, start: Int = 1_000) -> DailyRecommendations.Night {
        DailyRecommendations.Night(sourceId: "my-whoop", wakeDay: wakeDay,
                                   startedAt: start, endedAt: start + 28_800,
                                   asleepMinutes: 400, needMinutes: 480, hrv: 32, restingHr: 72)
    }

    func testRoundTrip() {
        RecommendationSnapshot.replace([night("2026-12-11", start: 2_000), night("2026-12-10")])
        let nights = RecommendationSnapshot.read()
        XCTAssertEqual(["2026-12-10", "2026-12-11"], nights.map(\.wakeDay)) // sorted by wakeDay
        XCTAssertEqual(400, nights[0].asleepMinutes)
        XCTAssertEqual(480, nights[0].needMinutes)
        XCTAssertEqual(32, nights[0].hrv)
        XCTAssertEqual(72, nights[0].restingHr)
        XCTAssertNotNil(RecommendationSnapshot.document().acceptedAt)
        XCTAssertEqual(false, RecommendationSnapshot.document().dailyDeliveryAllowed)
    }

    func testMaxNightsTrimsNewest() {
        let rows = (1...40).map { night(String(format: "2026-11-%02d", $0), start: 1_000 + $0) }
        RecommendationSnapshot.replace(rows)
        let nights = RecommendationSnapshot.read()
        XCTAssertEqual(31, nights.count)
        XCTAssertEqual("2026-11-10", nights.first?.wakeDay)  // 40 - 31 + 1: the newest 31 survive
        XCTAssertEqual("2026-11-40", nights.last?.wakeDay)
    }

    func testExpectedRevisionGuardRejectsStaleWrite() {
        RecommendationSnapshot.replace([night("2026-12-11")])
        let stale = RecommendationSnapshot.revision - 1
        RecommendationSnapshot.replace([night("2026-12-12")], expectedRevision: stale)
        XCTAssertEqual(["2026-12-11"], RecommendationSnapshot.read().map(\.wakeDay))
        // And clear carries the same guard.
        XCTAssertNil(RecommendationSnapshot.clear(expectedRevision: stale))
        XCTAssertEqual(["2026-12-11"], RecommendationSnapshot.read().map(\.wakeDay))
    }

    func testClearThenReplace() {
        RecommendationSnapshot.replace([night("2026-12-11")])
        let rev = RecommendationSnapshot.clear(expectedRevision: RecommendationSnapshot.revision)
        XCTAssertNotNil(rev)
        XCTAssertEqual([], RecommendationSnapshot.read())
        RecommendationSnapshot.replace([night("2026-12-12")], expectedRevision: rev)
        XCTAssertEqual(["2026-12-12"], RecommendationSnapshot.read().map(\.wakeDay))
    }

    func testWrongFormatReadsEmpty() throws {
        // A foreign document (format ≠ 1) parses fail-closed — empty document, no throw.
        try #"{"format":99,"nights":[{"source":"my-whoop","day":"2026-12-11","start":1000,"end":2000}]}"#
            .write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual([], RecommendationSnapshot.read())
        XCTAssertNil(RecommendationSnapshot.document().acceptedAt)
    }
}
