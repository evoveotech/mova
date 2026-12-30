import Foundation

/// Stores per-table pull highwater marks (the last `upTo` value from each
/// successful pull). Used as the `since` parameter for the next incremental
/// pull. Stored in UserDefaults (the cursor is not sensitive — it is just a
/// timestamp; tokens are in Keychain via `SyncAuthManager`).
struct SyncCursorStore {
    private let defaults: UserDefaults
    private let pullPrefix = "mova_sync_hw_"
    private let uploadPrefix = "mova_sync_ulw_"
    private let mutablePrefix = "mova_sync_mud_"
    private let mutableUpPrefix = "mova_sync_mup_"
    private let mutableSeqKey = "mova_sync_mud_seq"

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

    /// Stamp of the last local write the observer committed on a mutable
    /// table (0 = none recorded).
    func mutableStamp(_ table: String) -> Int64 {
        Int64(defaults.integer(forKey: mutablePrefix + table))
    }

    /// Stamp included in the table's last successful upload (absent = never
    /// uploaded → implicitly dirty until the first pass lands).
    func mutableUploadedStamp(_ table: String) -> Int64 {
        Int64(defaults.integer(forKey: mutableUpPrefix + table))
    }

    /// A mutable table needs uploading when a local write landed after its
    /// last upload — or when it never uploaded at all.
    func isMutableDirty(_ table: String) -> Bool {
        defaults.object(forKey: mutableUpPrefix + table) == nil
            || mutableStamp(table) > mutableUploadedStamp(table)
    }

    /// Called by the transaction observer when a write commits on the table.
    /// The stamp is a persisted sequence counter, not a clock — two writes in
    /// the same millisecond still order correctly.
    func noteMutableWrite(_ table: String) {
        let seq = defaults.integer(forKey: mutableSeqKey) + 1
        defaults.set(seq, forKey: mutableSeqKey)
        defaults.set(seq, forKey: mutablePrefix + table)
    }

    /// Called by `markSynced` after the rows the read saw uploaded. A write
    /// that landed meanwhile carries a LATER stamp, so the table stays dirty.
    func noteMutableUploaded(_ table: String, stamp: Int64) {
        defaults.set(Int(stamp), forKey: mutableUpPrefix + table)
    }

    /// Marks every mutable table dirty — used after a `.movabak` restore swaps
    /// the whole DB, so the restored snapshot converges on the server once.
    func markAllMutableDirty() {
        for table in SyncStreams.mutable { noteMutableWrite(table) }
    }

    /// Clears all pull highwaters and upload watermarks (called on account
    /// switch, sign-out, or deletion).
    func clear() {
        for table in SyncStreams.all {
            defaults.removeObject(forKey: pullPrefix + table)
            defaults.removeObject(forKey: uploadPrefix + table)
            defaults.removeObject(forKey: mutablePrefix + table)
            defaults.removeObject(forKey: mutableUpPrefix + table)
        }
    }
}
