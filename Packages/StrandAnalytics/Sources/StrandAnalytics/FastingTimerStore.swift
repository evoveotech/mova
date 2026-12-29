import Foundation
import WhoopStore

/// The fasting timer's store-coupled ops: each reads the running fast, runs the pure rule
/// (`FastingTimer`), and writes back what the rule returned. These are the wearer's own
/// actions — nothing here speaks on its own.
///
/// Kotlin twin: the `FoodStore` facade's fasting ops (`startFast`/`setFastTarget`/`stopFast`/
/// `noteMealIfFasting`/`pendingFastQuestion`/`answerFast`/`endedFastLines`/
/// `lastFastTargetMinutes`/`deleteFast`). Fork source: `Fasting/FastingTimer.swift`
/// (StrandCore) — same shape, `store:` kept because Swift analytics sees `WhoopStore`.
extension FastingTimer {

    // MARK: - Starting and stopping

    /// The length the next fast offers: the one chosen for the fast before, or none.
    /// Kotlin twin: `FoodStore.lastFastTargetMinutes`.
    public static func lastTargetMinutes(store: WhoopStore,
                                         deviceId: String = WhoopStore.fastingDeviceId) async -> Int? {
        (try? await store.latestFast(deviceId: deviceId))?.targetMinutes
    }

    /// Starts a fast at `now` aiming for `targetMinutes` (nil: no length). A fast that already
    /// runs is returned as it is: there is one clock, never two.
    /// Kotlin twin: `FoodStore.startFast`.
    @discardableResult
    public static func start(store: WhoopStore, now: Int, targetMinutes: Int?,
                             deviceId: String = WhoopStore.fastingDeviceId,
                             id: String = UUID().uuidString) async throws -> FastingWindow {
        if let running = try await store.runningFast(deviceId: deviceId) { return running }
        let fast = newFast(id: id, deviceId: deviceId, now: now, targetMinutes: targetMinutes)
        try await store.saveFastingWindow(fast)
        return fast
    }

    /// Changes the length of the running fast. Nil when no fast runs.
    /// Kotlin twin: `FoodStore.setFastTarget`.
    @discardableResult
    public static func setTarget(store: WhoopStore, minutes: Int?,
                                 deviceId: String = WhoopStore.fastingDeviceId) async throws -> FastingWindow? {
        guard var running = try await store.runningFast(deviceId: deviceId) else { return nil }
        running.targetMinutes = minutes.flatMap { $0 > 0 ? $0 : nil }
        try await store.saveFastingWindow(running)
        return running
    }

    /// Ends the running fast at `at`. `.kept` saves the end; `.dropped` (a stop within
    /// `minimumSeconds` of the start) removes the row; `.none` means no fast ran.
    /// Kotlin twin: `FoodStore.stopFast`.
    @discardableResult
    public static func stop(store: WhoopStore, at: Int,
                            deviceId: String = WhoopStore.fastingDeviceId) async throws -> StopOutcome {
        guard let running = try await store.runningFast(deviceId: deviceId) else { return .none }
        switch stopping(running, at: at) {
        case .dropped:
            try await store.deleteFastingWindow(id: running.id)
            return .dropped
        case .kept(let stopped):
            try await store.saveFastingWindow(stopped)
            return .kept(stopped)
        case .none:
            return .none
        }
    }

    // MARK: - A meal during a fast

    /// Called after meals were saved: the first one eaten during a running fast whose question
    /// was not asked yet is kept, so the next screen asks once whether it ended the fast.
    /// Kotlin twin: `FoodStore.noteMealIfFasting`.
    public static func noteMeal(store: WhoopStore, loggedAt: [Int], now: Int,
                                deviceId: String = WhoopStore.fastingDeviceId) async {
        guard let running = try? await store.runningFast(deviceId: deviceId),
              let noted = notingMeal(running, loggedAt: loggedAt, now: now) else { return }
        try? await store.saveFastingWindow(noted)
    }

    /// The running fast whose meal question waits to be asked, if any.
    /// Kotlin twin: `FoodStore.pendingFastQuestion`.
    public static func pendingQuestion(store: WhoopStore,
                                       deviceId: String = WhoopStore.fastingDeviceId) async -> FastingWindow? {
        guard let running = try? await store.runningFast(deviceId: deviceId),
              asksToEnd(running) else { return nil }
        return running
    }

    /// The wearer's answer: `endFast` ends the fast when the meal was eaten; either way the
    /// fast is not asked again. Kotlin twin: `FoodStore.answerFast`.
    @discardableResult
    public static func answer(store: WhoopStore, endFast: Bool, now: Int,
                              deviceId: String = WhoopStore.fastingDeviceId) async throws -> StopOutcome {
        guard let running = try await store.runningFast(deviceId: deviceId) else { return .none }
        let answered = answering(running, endFast: endFast, now: now)
        try await store.saveFastingWindow(answered.updated)
        guard let stopAt = answered.stopAt else { return .kept(answered.updated) }
        return try await stop(store: store, at: stopAt, deviceId: deviceId)
    }

    // MARK: - Reading back

    /// Fasts that ended in the last `days` days up to `now`, newest first.
    /// Kotlin twin: `FoodStore.endedFasts`.
    public static func ended(store: WhoopStore, now: Int, days: Int,
                             deviceId: String = WhoopStore.fastingDeviceId) async -> [FastingWindow] {
        let range = endedRange(now: now, days: days)
        return (try? await store.endedFasts(deviceId: deviceId, from: range.from, to: range.to)) ?? []
    }

    /// Removes a fast. True when a row went. Kotlin twin: `FoodStore.deleteFast`.
    @discardableResult
    public static func delete(store: WhoopStore, id: String) async -> Bool {
        (try? await store.deleteFastingWindow(id: id)) ?? false
    }
}
