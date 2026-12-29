import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - Goal facade (spec 027) — Repository's reach into the v51 goal store
//
// Kotlin's `GoalStore` resolves week boundaries internally (`weekAt`). The GRDB twin keeps ALL
// calendar math in `StrandAnalytics.Goals.goalWeek` (WhoopStore does not import the analytics package),
// so this facade is the caller that pre-resolves the instants `GoalStore` needs — mirroring what
// `GoalStore.kt` does inside `create`/`edit`, decision-for-decision.

extension Repository {

    /// `dao.snapshot()` — every goal newest-first with its targets and tracking spans.
    func trackedGoals() async throws -> [TrackedWorkoutGoal] {
        guard let store = await storeHandle() else { return [] }
        return try await store.trackedGoals()
    }

    /// `store.create(minimum, now, ZoneId.systemDefault())` — the first target stamps at the
    /// CURRENT week's Monday in the device's zone at creation time.
    func createGoal(minimum: Int) async throws {
        guard let store = await storeHandle() else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let zone = TimeZone.current.identifier
        let week = Goals.goalWeek(at: now, zoneId: zone)
        _ = try await store.createGoal(minimum: minimum, effectiveAtMs: week.startMs, nowMs: now, zoneId: zone)
    }

    /// `store.edit(id, minimum, now)` — the new target takes effect at the NEXT Monday resolved in
    /// the goal's STORED zone, never the device's current one. Returns false when the goal no
    /// longer exists (deleted between list load and save).
    @discardableResult
    func editGoalMinimum(id: Int64, minimum: Int) async throws -> Bool {
        guard let store = await storeHandle(),
              let tracked = try await store.trackedGoal(id: id) else { return false }
        let next = Goals.goalWeek(at: Int64(Date().timeIntervalSince1970 * 1000), zoneId: tracked.goal.zoneId).endMs
        try await store.editGoalMinimum(id: id, minimum: minimum, nextWeekStartMs: next)
        return true
    }

    /// `store.setPaused(id, paused, now)` — pausing closes open spans; resuming opens a span only
    /// when none is still tracking.
    func setGoalPaused(id: Int64, paused: Bool) async throws {
        guard let store = await storeHandle() else { return }
        try await store.setGoalPaused(id: id, paused: paused, nowMs: Int64(Date().timeIntervalSince1970 * 1000))
    }

    /// `store.delete(id)` — cascade drops target/interval rows; `workout` rows are never touched.
    func deleteGoal(id: Int64) async throws {
        guard let store = await storeHandle() else { return }
        try await store.deleteGoal(id: id)
    }
}
