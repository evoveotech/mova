import Foundation

/// Stores per-table pull highwater marks (the last `upTo` value from each
/// successful pull). Used as the `since` parameter for the next incremental
/// pull. Stored in UserDefaults (the cursor is not sensitive — it is just a
/// timestamp; tokens are in Keychain via `SyncAuthManager`).
struct SyncCursorStore {
    private let defaults = UserDefaults.standard
    private let prefix = "noop_sync_hw_"

    /// Returns the last `upTo` for the table, or 0 for a full pull.
    func getHighwater(_ table: String) -> Int64 {
        Int64(defaults.integer(forKey: prefix + table))
    }

    /// Sets the last `upTo` for the table after a successful pull.
    func setHighwater(_ table: String, upTo: Int64) {
        defaults.set(Int(upTo), forKey: prefix + table)
    }

    /// Clears all highwater marks (called on account switch or deletion).
    func clear() {
        for table in SyncStreams.all {
            defaults.removeObject(forKey: prefix + table)
        }
    }
}
