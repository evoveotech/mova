import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - Scheduled-session facade (spec 028) — Repository's reach into the v52 plan ledger
//
// The wearer operations are pure transitions in `StrandAnalytics.Plans` (WhoopStore does not
// import the analytics package), so this facade is the caller that applies a transition and then
// persists the row — mirroring `ScheduledSessionStore.kt`, where `ScheduledPlan` is directly
// visible, decision-for-decision. Same split as the goal facade in RepositoryGoals.swift.

extension Repository {

    /// Every scheduled entry with its reconcile answers — `Plans.reconcile` over the full ledger
    /// and the recorded-session day keys (retained `workout` rows ∪ completed native
    /// `liftSession` starts, deduped by startTs, resolved in the device's current zone).
    /// Kotlin twin: `ScheduledSessionStore.all` + `ScheduledPlan.reconcile`.
    func resolvedScheduled() async -> [ResolvedScheduled] {
        guard let store = await storeHandle() else { return [] }
        let rows = (try? await store.scheduledSessions()) ?? []
        return Plans.reconcile(rows.map(Self.scheduledSession),
                               workoutDayKeys: await recordedDayKeys(store: store),
                               today: Plans.dayKey(at: Int(Date().timeIntervalSince1970),
                                                   zoneId: TimeZone.current.identifier))
    }

    /// The window `from`…`to` (inclusive `yyyy-MM-dd` keys) with reconcile answers — the Planned
    /// section's input. Kotlin twin: `ScheduledSessionStore.window` + `ScheduledPlan.reconcile`.
    func resolvedScheduled(from: String, to: String) async -> [ResolvedScheduled] {
        guard let store = await storeHandle() else { return [] }
        let rows = (try? await store.scheduledSessions(from: from, to: to)) ?? []
        return Plans.reconcile(rows.map(Self.scheduledSession),
                               workoutDayKeys: await recordedDayKeys(store: store),
                               today: Plans.dayKey(at: Int(Date().timeIntervalSince1970),
                                                   zoneId: TimeZone.current.identifier))
    }

    /// `Plans.planSummary` over the reconciled ledger — "N of M done" per plan.
    /// Kotlin twin: `ScheduledPlan.planSummary`.
    func planSummaries() async -> [String: PlanSummary] {
        Plans.planSummary(await resolvedScheduled())
    }

    /// `ScheduledPlan.scheduled` — a new `planned` row; `title` snapshots the program's name.
    /// Kotlin twin: `ScheduledSessionStore.schedule`.
    @discardableResult
    func scheduleProgram(_ program: LiftProgramRow, day: String, planId: String?) async throws -> ScheduledSessionRow {
        let now = Int(Date().timeIntervalSince1970)
        let entry = Plans.scheduled(id: UUID().uuidString, programId: program.id, planId: planId,
                                    day: day, title: program.name, now: now)
        let row = ScheduledSessionRow(entry)
        guard let store = await storeHandle() else { return row }
        try await store.upsertScheduledSession(row)
        return row
    }

    /// `ScheduledPlan.moved` — keeps the first planned day in `movedFrom`; revives a skipped row.
    /// A stored `done` row is left untouched. Kotlin twin: `ScheduledSessionStore.move`.
    @discardableResult
    func moveScheduled(id: String, toDay: String) async throws -> ScheduledSessionRow? {
        try await transition(id: id) { entry in
            entry.status == .done ? entry : Plans.moved(entry, toDay: toDay, now: Int(Date().timeIntervalSince1970))
        }
    }

    /// `ScheduledPlan.skipped`. Kotlin twin: `ScheduledSessionStore.skip`.
    @discardableResult
    func skipScheduled(id: String) async throws -> ScheduledSessionRow? {
        try await transition(id: id) { Plans.skipped($0, now: Int(Date().timeIntervalSince1970)) }
    }

    /// `ScheduledPlan.completed` — the wearer's explicit claim, no workout required.
    /// Kotlin twin: `ScheduledSessionStore.markDone`.
    @discardableResult
    func completeScheduled(id: String) async throws -> ScheduledSessionRow? {
        try await transition(id: id) { Plans.completed($0, now: Int(Date().timeIntervalSince1970)) }
    }

    /// `ScheduledPlan.resumed` — a skipped row back to `planned` on its current day.
    /// Kotlin twin: `ScheduledSessionStore.resume`.
    @discardableResult
    func resumeScheduled(id: String) async throws -> ScheduledSessionRow? {
        try await transition(id: id) { Plans.resumed($0, now: Int(Date().timeIntervalSince1970)) }
    }

    /// `ScheduledSessionDao.deleteById` — the wearer's own remove.
    /// Kotlin twin: `ScheduledSessionStore.remove`.
    func deleteScheduled(id: String) async throws {
        guard let store = await storeHandle() else { return }
        try await store.deleteScheduledSession(id: id)
    }

    /// `yyyy-MM-dd` keys of every recorded session that can complete a plan day: the retained
    /// workout history (the same filtered list the Workouts tab renders — strap rows, imports and
    /// the `workout` twin every saved lift writes) ∪ native `liftSession` starts. The startTs set
    /// collapses Apple's lift↔workout pair while keeping Android's standalone sessions — the
    /// parity rule FR-04 fixes.
    private func recordedDayKeys(store: WhoopStore) async -> [String] {
        var starts = Set((await workoutRows()).map(\.startTs))
        let lifts = (try? await store.liftSessions(deviceId: deviceId, fromTs: 0,
                                                 toTs: Int(Date().timeIntervalSince1970) + 86_400)) ?? []
        starts.formUnion(lifts.filter { $0.endTs != nil }.map(\.startTs))
        let zone = TimeZone.current.identifier
        return starts.map { Plans.dayKey(at: $0, zoneId: zone) }
    }

    private func transition(id: String,
                            apply: (ScheduledSession) -> ScheduledSession) async throws -> ScheduledSessionRow? {
        guard let store = await storeHandle(),
              let existing = try await store.scheduledSession(id: id) else { return nil }
        let next = ScheduledSessionRow(apply(Self.scheduledSession(existing)))
        try await store.upsertScheduledSession(next)
        return next
    }

    static func scheduledSession(_ row: ScheduledSessionRow) -> ScheduledSession {
        ScheduledSession(id: row.id, planId: row.planId, programId: row.programId, day: row.day,
                         title: row.title,
                         status: ScheduledSession.Status(rawValue: row.status) ?? .planned,
                         movedFrom: row.movedFrom, createdAt: row.createdAt, updatedAt: row.updatedAt)
    }
}

extension ScheduledSessionRow {
    init(_ entry: ScheduledSession) {
        self.init(id: entry.id, planId: entry.planId, programId: entry.programId, day: entry.day,
                  title: entry.title, status: entry.status.rawValue, movedFrom: entry.movedFrom,
                  createdAt: entry.createdAt, updatedAt: entry.updatedAt)
    }
}
