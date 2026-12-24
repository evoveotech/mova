import Foundation

/// Stores per-table pull highwater marks (the last `upTo` value from each
/// successful pull). Used as the `since` parameter for the next incremental
/// pull. Stored in UserDefaults (the cursor is not sensitive — it is just a
/// timestamp; tokens are in Keychain via `SyncAuthManager`).
struct SyncCursorStore {
    private let defaults: UserDefaults
    private let pullPrefix = "mova_sync_hw_"
    private let uploadPrefix = "mova_sync_ulw_"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Returns the last `upTo` for the table, or 0 for a full pull.
    func getHighwater(_ table: String) -> Int64 {
        Int64(defaults.integer(forKey: pullPrefix + table))
    }

    /// Sets the last `upTo` for the table after a successful pull.
    func setHighwater(_ table: String, upTo: Int64) {
        defaults.set(Int(upTo), forKey: pullPrefix + table)
    }

    /// Returns the last uploaded watermark for the table, or 0 for a full push.
    /// Used by the data source for watermark-driven append-table uploads.
    func getUploadWatermark(_ table: String) -> Int64 {
        Int64(defaults.integer(forKey: uploadPrefix + table))
    }

    /// Sets the last uploaded watermark after a successful push.
    func setUploadWatermark(_ table: String, upTo: Int64) {
        defaults.set(Int(upTo), forKey: uploadPrefix + table)
    }

    /// Clears all pull highwaters and upload watermarks (called on account
    /// switch, sign-out, or deletion).
    func clear() {
        for table in SyncStreams.all {
            defaults.removeObject(forKey: pullPrefix + table)
            defaults.removeObject(forKey: uploadPrefix + table)
        }
    }
}
