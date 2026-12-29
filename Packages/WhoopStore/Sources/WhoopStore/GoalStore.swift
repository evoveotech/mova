import Foundation
import GRDB

// MARK: - v51 store: weekly workout goals (Swift twin of Android `GoalStore.kt`)
//
// GoalStore.swift — GRDB CRUD over `workoutGoal` / `workoutGoalTarget` / `workoutGoalInterval`
// (migration `v51-workout-goals`). These are the tables Feature 008 created Room-side only;
// this store is the Apple twin — same rows, same lifecycle semantics, timestamps in epoch
// MILLISECONDS matching the Kotlin entities.
//
// Layering note: Kotlin's `create`/`edit` resolve week boundaries internally (`weekAt`). Here the
// caller passes the already-resolved `effectiveAtMs`/`nextWeekStartMs` computed by
// `StrandAnalytics.goalWeek(at:zoneId:)` — WhoopStore does not import StrandAnalytics, and keeping
// all calendar math in the pure package leaves exactly one implementation of the rule per platform.

/// `workoutGoal` row — one weekly workout-count goal.
public struct WorkoutGoalRow: Equatable, Codable, Sendable {
    public var id: Int64
    public var createdAt: Int64     // epoch ms
    public var zoneId: String       // goal weeks resolve in THIS zone, not the device's current one

    public init(id: Int64, createdAt: Int64, zoneId: String) {
        self.id = id
        self.createdAt = createdAt
        self.zoneId = zoneId
    }

    static func decode(_ row: Row) -> WorkoutGoalRow {
        WorkoutGoalRow(id: row["id"], createdAt: row["createdAt"], zoneId: row["zoneId"])
    }
}

/// `workoutGoalTarget` row — `minimum` applies from `effectiveAt` (a Monday week-start, epoch ms).
public struct WorkoutGoalTargetRow: Equatable, Codable, Sendable {
    public var goalId: Int64
    public var effectiveAt: Int64   // epoch ms
    public var minimum: Int

    public init(goalId: Int64, effectiveAt: Int64, minimum: Int) {
        self.goalId = goalId
        self.effectiveAt = effectiveAt
        self.minimum = minimum
    }

    static func decode(_ row: Row) -> WorkoutGoalTargetRow {
        WorkoutGoalTargetRow(goalId: row["goalId"], effectiveAt: row["effectiveAt"], minimum: row["minimum"])
    }
}

/// `workoutGoalInterval` row — tracking span; `nil` endedAt means still tracking.
public struct WorkoutGoalIntervalRow: Equatable, Codable, Sendable {
    public var goalId: Int64
    public var startedAt: Int64     // epoch ms
    public var endedAt: Int64?      // epoch ms; nil = open

    public init(goalId: Int64, startedAt: Int64, endedAt: Int64?) {
        self.goalId = goalId
        self.startedAt = startedAt
        self.endedAt = endedAt
    }

    static func decode(_ row: Row) -> WorkoutGoalIntervalRow {
        WorkoutGoalIntervalRow(goalId: row["goalId"], startedAt: row["startedAt"], endedAt: row["endedAt"])
    }
}

/// A goal with its target history and tracking spans — mirror of `TrackedWorkoutGoal`.
public struct TrackedWorkoutGoal: Equatable, Sendable {
    public var goal: WorkoutGoalRow
    public var targets: [WorkoutGoalTargetRow]
    public var intervals: [WorkoutGoalIntervalRow]

    /// Kotlin: `intervals.none { it.endedAt == null }` — no open span means paused.
    public var paused: Bool { intervals.allSatisfy { $0.endedAt != nil } }
}

extension WhoopStore {

    /// Kotlin `create(minimum, now, zone)`: writes the goal, its first target at the CURRENT week's
    /// Monday-start (`effectiveAtMs`, resolved by `goalWeek` in the caller), and opens tracking at
    /// `nowMs` — one transaction, mirroring Room's `withTransaction`. Kotlin twin: `GoalStore.create`.
    @discardableResult
    public func createGoal(
        minimum: Int,
        effectiveAtMs: Int64,
        nowMs: Int64,
        zoneId: String
    ) async throws -> Int64 {
        precondition(minimum > 0, "goal minimum must be positive")
        return try syncWrite { db in
            try db.execute(
                sql: "INSERT INTO workoutGoal (createdAt, zoneId) VALUES (?, ?)",
                arguments: [nowMs, zoneId]
            )
            let id = db.lastInsertedRowID
            try db.execute(
                sql: "INSERT OR REPLACE INTO workoutGoalTarget (goalId, effectiveAt, minimum) VALUES (?, ?, ?)",
                arguments: [id, effectiveAtMs, minimum]
            )
            try db.execute(
                sql: "INSERT INTO workoutGoalInterval (goalId, startedAt, endedAt) VALUES (?, ?, NULL)",
                arguments: [id, nowMs]
            )
            return id
        }
    }

    /// Kotlin `edit(id, minimum, now)`: the new target takes effect at `nextWeekStartMs` — the
    /// caller resolves it from the goal's stored zone — never rewriting the running week.
    /// Kotlin twin: `GoalStore.edit`.
    public func editGoalMinimum(id: Int64, minimum: Int, nextWeekStartMs: Int64) async throws {
        precondition(minimum > 0, "goal minimum must be positive")
        try syncWrite { db in
            guard try Row.fetchOne(db, sql: "SELECT id FROM workoutGoal WHERE id = ?", arguments: [id]) != nil else { return }
            try db.execute(
                sql: "INSERT OR REPLACE INTO workoutGoalTarget (goalId, effectiveAt, minimum) VALUES (?, ?, ?)",
                arguments: [id, nextWeekStartMs, minimum]
            )
        }
    }

    /// Kotlin `setPaused(id, paused, now)`: pausing closes every open span at
    /// `max(startedAt, now)`; resuming opens a span only when none is still tracking.
    /// Kotlin twin: `GoalStore.setPaused`.
    public func setGoalPaused(id: Int64, paused: Bool, nowMs: Int64) async throws {
        try syncWrite { db in
            guard try Row.fetchOne(db, sql: "SELECT id FROM workoutGoal WHERE id = ?", arguments: [id]) != nil else { return }
            if paused {
                try db.execute(
                    sql: """
                        UPDATE workoutGoalInterval
                        SET endedAt = MAX(startedAt, ?)
                        WHERE goalId = ? AND endedAt IS NULL
                        """,
                    arguments: [nowMs, id]
                )
            } else {
                let tracking = try Bool.fetchOne(
                    db,
                    sql: "SELECT EXISTS(SELECT 1 FROM workoutGoalInterval WHERE goalId = ? AND endedAt IS NULL)",
                    arguments: [id]
                ) ?? false
                if !tracking {
                    try db.execute(
                        sql: "INSERT INTO workoutGoalInterval (goalId, startedAt, endedAt) VALUES (?, ?, NULL)",
                        arguments: [id, nowMs]
                    )
                }
            }
        }
    }

    /// Kotlin `delete`: cascade drops target + interval rows; `workout` rows are never touched.
    /// Kotlin twin: `GoalStore.delete`.
    public func deleteGoal(id: Int64) async throws {
        try syncWrite { db in
            try db.execute(sql: "DELETE FROM workoutGoal WHERE id = ?", arguments: [id])
        }
    }

    /// `dao.snapshot()` — every goal newest-first with its targets and spans.
    /// Kotlin twin: `WorkoutGoalDao.snapshot`.
    public nonisolated func trackedGoals() async throws -> [TrackedWorkoutGoal] {
        try syncRead { db in
            try Row.fetchAll(db, sql: "SELECT * FROM workoutGoal ORDER BY id DESC")
                .map(WorkoutGoalRow.decode)
                .map { goal in try Self.tracked(goal, db: db) }
        }
    }

    /// `dao.tracked(id)`. Kotlin twin: `WorkoutGoalDao.tracked`.
    public nonisolated func trackedGoal(id: Int64) async throws -> TrackedWorkoutGoal? {
        try syncRead { db in
            guard let goal = try Row.fetchOne(db, sql: "SELECT * FROM workoutGoal WHERE id = ?", arguments: [id])
                .map(WorkoutGoalRow.decode) else { return nil }
            return try Self.tracked(goal, db: db)
        }
    }

    private static func tracked(_ goal: WorkoutGoalRow, db: Database) throws -> TrackedWorkoutGoal {
        TrackedWorkoutGoal(
            goal: goal,
            targets: try Row.fetchAll(
                db,
                sql: "SELECT * FROM workoutGoalTarget WHERE goalId = ? ORDER BY effectiveAt",
                arguments: [goal.id]
            ).map(WorkoutGoalTargetRow.decode),
            intervals: try Row.fetchAll(
                db,
                sql: "SELECT * FROM workoutGoalInterval WHERE goalId = ? ORDER BY startedAt",
                arguments: [goal.id]
            ).map(WorkoutGoalIntervalRow.decode)
        )
    }
}
