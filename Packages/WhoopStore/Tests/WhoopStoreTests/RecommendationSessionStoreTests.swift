import XCTest
@testable import WhoopStore

/// Spec 029: `recommendationSessions` — the Room `observeRecommendationSessions`
/// twin the guidance-evidence verifier reads. Kotlin semantics: every session a
/// device owns with `startTs BETWEEN ? AND ?` (inclusive both ends), unbounded.
final class RecommendationSessionStoreTests: XCTestCase {

    private func path() -> String {
        NSTemporaryDirectory() + "recsession-\(UUID().uuidString).sqlite"
    }

    private func seed(_ store: WhoopStore, device: String, start: Int, end: Int,
                      userEdited: Bool = false, startTsAdjusted: Int? = nil) async throws {
        try await store.syncWrite { db in
            try db.execute(
                sql: """
                    INSERT INTO sleepSession (deviceId, startTs, endTs, efficiency, restingHr, avgHrv,
                                              stagesJSON, userEdited, startTsAdjusted)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                arguments: [device, start, end, 90.0, 50, 60.0, "[]",
                            userEdited, startTsAdjusted])
        }
    }

    func testBetweenWindowDeviceScopeAndColumns() async throws {
        let path = path()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let store = try await WhoopStore(path: path)

        try await seed(store, device: "my-whoop", start: 1_000, end: 2_000)
        try await seed(store, device: "my-whoop", start: 5_000, end: 6_000,
                       userEdited: true, startTsAdjusted: 4_980)
        try await seed(store, device: "my-whoop", start: 9_000, end: 9_500)
        try await seed(store, device: "whoop-abc", start: 5_000, end: 6_000)

        let all = try await store.recommendationSessions(deviceId: "my-whoop", from: 0, to: 10_000)
        XCTAssertEqual([1_000, 5_000, 9_000], all.map(\.startTs).sorted())
        // The read carries the intact-check fields verbatim: edited flag, adjusted onset, device.
        let edited = all.first { $0.startTs == 5_000 }
        XCTAssertEqual(true, edited?.userEdited)
        XCTAssertEqual(4_980, edited?.startTsAdjusted)
        XCTAssertEqual("my-whoop", edited?.deviceId)

        // BETWEEN is inclusive at both ends, exclusive of other devices.
        let edge = try await store.recommendationSessions(deviceId: "my-whoop", from: 1_000, to: 5_000)
        XCTAssertEqual([1_000, 5_000], edge.map(\.startTs).sorted())
        let foreign = try await store.recommendationSessions(deviceId: "whoop-abc", from: 0, to: 10_000)
        XCTAssertEqual([5_000], foreign.map(\.startTs))
        XCTAssertEqual("whoop-abc", foreign.first?.deviceId)

        // No LIMIT — a wide range returns every owned row.
        let empty = try await store.recommendationSessions(deviceId: "nobody", from: 0, to: 10_000)
        XCTAssertTrue(empty.isEmpty)
    }
}
