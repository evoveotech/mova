import XCTest
@testable import WhoopStore

/// Mirror of the Kotlin `ScheduledSessionStore` semantics — same lifecycle over the v52 table:
/// seed program/plan, schedule, transition, window queries, reopen, and FK cascades.
final class ScheduledSessionStoreTests: XCTestCase {

    private func path() -> String {
        NSTemporaryDirectory() + "scheduled-\(UUID().uuidString).sqlite"
    }

    private func seedProgramAndPlan(_ store: WhoopStore) async throws {
        try await store.syncWrite { db in
            try db.execute(
                sql: "INSERT INTO liftProgram (id, deviceId, name, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?)",
                arguments: ["prog-1", "dev", "Pull and legs", 100, 100]
            )
            try db.execute(
                sql: "INSERT INTO liftProgram (id, deviceId, name, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?)",
                arguments: ["prog-2", "dev", "Upper A", 100, 100]
            )
            try db.execute(
                sql: "INSERT INTO liftPlan (id, deviceId, name, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?)",
                arguments: ["plan-1", "dev", "Spring block", 100, 100]
            )
        }
    }

    private func row(_ id: String, day: String, planId: String? = nil, programId: String = "prog-1",
                     status: String = "planned", movedFrom: String? = nil,
                     createdAt: Int = 1000) -> ScheduledSessionRow {
        ScheduledSessionRow(id: id, planId: planId, programId: programId, day: day,
                            title: "Pull and legs", status: status, movedFrom: movedFrom,
                            createdAt: createdAt, updatedAt: createdAt)
    }

    func testLifecycleWindowAndReopen() async throws {
        let path = path()
        defer { try? FileManager.default.removeItem(atPath: path) }

        var store = try await WhoopStore(path: path)
        try await seedProgramAndPlan(store)

        try await store.upsertScheduledSession(row("s1", day: "2026-12-15", planId: "plan-1"))
        try await store.upsertScheduledSession(row("s2", day: "2026-12-17", planId: "plan-1"))
        try await store.upsertScheduledSession(row("s3", day: "2026-12-18", programId: "prog-2",
                                                   status: "moved", movedFrom: "2026-12-16"))

        // Window: inclusive both ends, day order.
        let window = try await store.scheduledSessions(from: "2026-12-15", to: "2026-12-17")
        XCTAssertEqual(["s1", "s2"], window.map(\.id))

        let one = try await store.scheduledSession(id: "s3")
        XCTAssertEqual("moved", one?.status)
        XCTAssertEqual("2026-12-16", one?.movedFrom)

        // Reopen leg — same assertions across a close/reopen like the Kotlin persistence tests.
        store = try await WhoopStore(path: path)
        let all = try await store.scheduledSessions()
        XCTAssertEqual(["s1", "s2", "s3"], all.map(\.id))
        XCTAssertEqual("Pull and legs", all.first?.title)

        try await store.deleteScheduledSession(id: "s2")
        let remaining = try await store.scheduledSessions()
        XCTAssertEqual(["s1", "s3"], remaining.map(\.id))
    }

    func testPlanAndProgramDeletesCascade() async throws {
        let path = path()
        defer { try? FileManager.default.removeItem(atPath: path) }

        let store = try await WhoopStore(path: path)
        try await seedProgramAndPlan(store)
        try await store.upsertScheduledSession(row("s1", day: "2026-12-15", planId: "plan-1"))
        try await store.upsertScheduledSession(row("s2", day: "2026-12-16", programId: "prog-2"))
        try await store.upsertScheduledSession(row("s3", day: "2026-12-17", planId: "plan-1"))

        try await store.syncWrite { db in
            try db.execute(sql: "DELETE FROM liftPlan WHERE id = ?", arguments: ["plan-1"])
        }
        // planId FK cascade removes s1 and s3; the ad-hoc s2 survives.
        let afterPlanDelete = try await store.scheduledSessions()
        XCTAssertEqual(["s2"], afterPlanDelete.map(\.id))

        try await store.syncWrite { db in
            try db.execute(sql: "DELETE FROM liftProgram WHERE id = ?", arguments: ["prog-2"])
        }
        let afterProgramDelete = try await store.scheduledSessions()
        XCTAssertTrue(afterProgramDelete.isEmpty)
    }
}
