import Foundation

/// Keeps the ordering between the Health import and the cache that feeds Today.
/// HealthKit writes to the local store first; only then is the visible repository refreshed.
@MainActor
enum HealthSyncRefreshCoordinator {
    static func run(sync: () async -> Void, refresh: () async -> Void) async {
        await sync()
        await refresh()
    }

    /// 036/FR-05: whether the `.active` catch-up should run `health.sync`. A sync younger than
    /// `floor` has already read anything new — unless an observer wake marked data pending (probe
    /// hit inside coverage, or its ingest was refused while the bridge was busy). `age < 0` is a
    /// backwards wall clock — run rather than stall (same reasoning as the observer-coalesce gate).
    /// Pure so the gate is pinned on macOS; `HealthKitBridge.foregroundCatchUpDue` is iOS-only.
    static func catchUpDue(lastSync: Date?, pendingData: Bool, now: Date, floor: TimeInterval) -> Bool {
        if pendingData { return true }
        guard let lastSync else { return true }
        let age = now.timeIntervalSince(lastSync)
        return age < 0 || age >= floor
    }
}
