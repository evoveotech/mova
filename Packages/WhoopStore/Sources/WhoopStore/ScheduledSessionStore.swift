import Foundation
import GRDB

// MARK: - v52 store: scheduled sessions (Swift twin of Android `ScheduledSessionStore.kt`)
//
// GRDB CRUD over `scheduledSession` (migration `v52-scheduled-sessions`) — one dated commitment
// "program X on day Y". Programs and plans stay templates; this table is the ledger.
//
// Layering note (same as GoalStore): the wearer operations — move keeping the first planned day,
// skip, explicit done, resume — are pure transitions in `StrandAnalytics.Plans`, and WhoopStore
// does not import the analytics package. Callers apply the transition and hand the store the row
// to persist; the store only reads and writes, mirroring Room's upsert DAO.

/// `scheduledSession` row — mirrors Kotlin `ScheduledSessionRow` and analytics `ScheduledSession`.
public struct ScheduledSessionRow: Equatable, Codable, Sendable, Identifiable {
    public var id: String
    /// The `liftPlan` the session was scheduled under, or nil for an ad-hoc program session.
    public var planId: String?
    /// The `liftProgram` the session runs.
    public var programId: String
    /// "yyyy-MM-dd", the local day the entry is for.
    public var day: String
    /// The program's name at schedule time — a rename later must not rewrite the commitment.
    public var title: String
    /// `planned` | `moved` | `skipped` | `done` — wearer actions only; a workout completing the
    /// day is derived on read (`Plans.reconcile`), never written back here.
    public var status: String
    /// The day the entry was first planned for, once it moved; kept across further moves.
    public var movedFrom: String?
    /// Unix seconds.
    public var createdAt: Int
    public var updatedAt: Int

    public init(id: String, planId: String?, programId: String, day: String, title: String,
                status: String, movedFrom: String?, createdAt: Int, updatedAt: Int) {
        self.id = id; self.planId = planId; self.programId = programId; self.day = day
        self.title = title; self.status = status; self.movedFrom = movedFrom
        self.createdAt = createdAt; self.updatedAt = updatedAt
    }

    static func decode(_ row: Row) -> ScheduledSessionRow {
        ScheduledSessionRow(id: row["id"], planId: row["planId"], programId: row["programId"],
                            day: row["day"], title: row["title"], status: row["status"],
                            movedFrom: row["movedFrom"], createdAt: row["createdAt"],
                            updatedAt: row["updatedAt"])
    }
}

extension WhoopStore {

    /// Entries from `from` through `to` (inclusive `yyyy-MM-dd` keys), day order — the window the
    /// Workout surfaces render. Kotlin twin: `ScheduledSessionDao.window`.
    public nonisolated func scheduledSessions(from: String, to: String) async throws -> [ScheduledSessionRow] {
        try syncRead { db in
            try Row.fetchAll(
                db,
                sql: "SELECT * FROM scheduledSession WHERE day >= ? AND day <= ? ORDER BY day, createdAt, id",
                arguments: [from, to]
            ).map(ScheduledSessionRow.decode)
        }
    }

    /// One entry by id. Kotlin twin: `ScheduledSessionDao.byId`.
    public nonisolated func scheduledSession(id: String) async throws -> ScheduledSessionRow? {
        try syncRead { db in
            try Row.fetchOne(db, sql: "SELECT * FROM scheduledSession WHERE id = ?", arguments: [id])
                .map(ScheduledSessionRow.decode)
        }
    }

    /// Every entry, day order — the input the per-plan summary reconciles.
    /// Kotlin twin: `ScheduledSessionDao.all`.
    public nonisolated func scheduledSessions() async throws -> [ScheduledSessionRow] {
        try syncRead { db in
            try Row.fetchAll(db, sql: "SELECT * FROM scheduledSession ORDER BY day, createdAt, id")
                .map(ScheduledSessionRow.decode)
        }
    }

    /// Writes a row, replacing one with the same id — the persistence half of every wearer
    /// operation (`Plans.scheduled`/`moved`/`skipped`/`completed`/`resumed` run in the caller).
    /// Kotlin twin: `ScheduledSessionDao.put`.
    public func upsertScheduledSession(_ row: ScheduledSessionRow) async throws {
        try syncWrite { db in
            try db.execute(
                sql: """
                    INSERT OR REPLACE INTO scheduledSession
                      (id, planId, programId, day, title, status, movedFrom, createdAt, updatedAt)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                arguments: [row.id, row.planId, row.programId, row.day, row.title, row.status,
                            row.movedFrom, row.createdAt, row.updatedAt]
            )
        }
    }

    /// Removes one scheduled entry. Plan/program deletions cascade through the FKs — this is the
    /// wearer's own remove. Kotlin twin: `ScheduledSessionDao.deleteById`.
    public func deleteScheduledSession(id: String) async throws {
        try syncWrite { db in
            try db.execute(sql: "DELETE FROM scheduledSession WHERE id = ?", arguments: [id])
        }
    }
}
