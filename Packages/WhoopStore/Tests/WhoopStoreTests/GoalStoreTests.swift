import XCTest
@testable import WhoopStore

/// Mirror of Android `GoalPersistenceTest.kt` — same lifecycle, same expected rows. Reopen leg uses
/// a file-backed store like `MigrationTests` (the Kotlin test closes and reopens the Room DB).
final class GoalStoreTests: XCTestCase {

    private let zone = "Europe/Berlin"
    // Kotlin fixture: now = 2026-12-11T09:30:00Z
    private let nowMs: Int64 = 1_766_979_000_000 + 34_200_000

    private func path() -> String {
        NSTemporaryDirectory() + "goalstore-\(UUID().uuidString).sqlite"
    }

    private func tracked(_ store: WhoopStore) async throws -> TrackedWorkoutGoal {
        let goals = try await store.trackedGoals()
        return try XCTUnwrap(goals.singleOrNil())
    }

    func testTargetAndTrackingHistorySurviveReopenAndDeletePreservesWorkouts() async throws {
        let path = path()
        defer { try? FileManager.default.removeItem(atPath: path) }

        // weekAt(now, Europe/Berlin): Fri 2026-12-11 → Monday 2026-12-07 00:00 CET = 23:00 UTC.
        let weekStartMs: Int64 = {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: "Europe/Berlin")!
            let monday = cal.date(from: DateComponents(year: 2026, month: 12, day: 7))!
            return Int64(monday.timeIntervalSince1970 * 1000)
        }()
        let nextWeekStartMs = weekStartMs + 7 * 86_400_000

        var store = try await WhoopStore(path: path)
        // The Kotlin test proves deleting a goal leaves `workout` rows alone — seed one first.
        try await store.syncWrite { db in
            try db.execute(
                sql: "INSERT INTO workout (deviceId, startTs, endTs, sport, source) VALUES (?, ?, ?, ?, ?)",
                arguments: ["my-whoop", nowMs / 1000, nowMs / 1000 + 1800, "Running", "manual"]
            )
        }

        let id = try await store.createGoal(minimum: 3, effectiveAtMs: weekStartMs, nowMs: nowMs, zoneId: zone)
        try await store.editGoalMinimum(id: id, minimum: 4, nextWeekStartMs: nextWeekStartMs)
        try await store.editGoalMinimum(id: id, minimum: 5, nextWeekStartMs: nextWeekStartMs)
        try await store.setGoalPaused(id: id, paused: true, nowMs: nowMs + 180_000)
        try await store.setGoalPaused(id: id, paused: true, nowMs: nowMs + 240_000)
        let pausedState = try await tracked(store).paused
        XCTAssertTrue(pausedState)
        try await store.setGoalPaused(id: id, paused: false, nowMs: nowMs + 300_000)
        try await store.setGoalPaused(id: id, paused: false, nowMs: nowMs + 360_000)

        let expected = try await tracked(store)
        XCTAssertEqual([3, 5], expected.targets.map(\.minimum))
        XCTAssertEqual(nextWeekStartMs, expected.targets.map(\.effectiveAt).max())
        XCTAssertEqual(2, expected.intervals.count)

        // Reopen leg — same assertions the Kotlin test makes across a Room close/reopen.
        store = try await WhoopStore(path: path)
        let reopened = try await tracked(store)
        XCTAssertEqual(expected, reopened)

        try await store.deleteGoal(id: id)
        let remaining = try await store.trackedGoals()
        XCTAssertTrue(remaining.isEmpty)
        let workouts = try store.syncRead { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM workout WHERE deviceId = ?", arguments: ["my-whoop"])
        }
        XCTAssertEqual(1, workouts)
    }
}

private extension Array {
    func singleOrNil() -> Element? { count == 1 ? first : nil }
}
