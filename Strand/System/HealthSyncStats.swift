import Foundation

/// #1578: what the HealthKit observer path actually cost this session.
///
/// The battery question that prompted this — "is Apple Health sync draining the phone?" — could not be
/// answered from an exported log, because nothing on that path measured anything. The optimisation that
/// came with it (coalescing observer wakes) is itself unmeasured for the same reason, so it cannot be
/// evaluated after the fact either. This is the missing half: counts and a duration, in the header the
/// reporter already sends.
///
/// Deliberately counts WAKES separately from SYNCS. Coalescing reduces the work per wake, not the number
/// of wakes — iOS still resumes the process for every observer notification, and if that resume is the
/// dominant cost then this ratio is what says so. A log showing many wakes and few syncs means the
/// coalescing is working AND that the remaining cost is the wake itself, which would call for a different
/// fix (fewer observers, or dropping background delivery for the chatty types) rather than more of this
/// one.
///
/// In `Strand/` rather than `StrandiOS/` on purpose: this is shared-target, so `StrandTests` can reach it.
/// A type placed beside `HealthKitBridge` would be testable by nothing.
///
/// Counts and milliseconds only — no sample values, no timestamps, same privacy class as the rest of the
/// header. Process-lifetime, never persisted.
@MainActor
enum HealthSyncStats {

    /// Observer notifications handled, whether or not they led to a sync.
    private(set) static var wakes = 0
    /// Wakes that ran a full sync.
    private(set) static var syncs = 0
    /// Wakes that stood down because a recent sync already covered their window.
    private(set) static var coalesced = 0
    /// Wakes that found no new samples at all (a spurious notification).
    private(set) static var emptyWakes = 0
    /// Cumulative wall time inside `sync()`, milliseconds.
    private(set) static var syncMillis = 0

    static func recordWake() { wakes += 1 }
    static func recordEmptyWake() { emptyWakes += 1 }
    static func recordCoalesced() { coalesced += 1 }
    static func recordSync(millis: Int) { syncs += 1; syncMillis += max(0, millis) }

    /// Write-back passes that saved HR samples, and the totals they carried.
    private(set) static var hrWritebacks = 0
    private(set) static var hrBucketsSaved = 0
    /// Prior samples the delete removed — counted from the persisted written-map, so a first-run
    /// write-back (no map) reports what is KNOWN deleted rather than guessing. Cumulative wall
    /// time inside the delete+save phases, milliseconds.
    private(set) static var hrBucketsDeleted = 0
    private(set) static var hrWriteMillis = 0
    /// Write-back passes whose 48 h HR window was byte-identical to the last write — these used
    /// to delete + re-save ~3k samples each for no change at all.
    private(set) static var hrWritebacksSkipped = 0

    static func recordHRWriteback(buckets: Int, deleted: Int, millis: Int) {
        hrWritebacks += 1; hrBucketsSaved += buckets
        hrBucketsDeleted += deleted; hrWriteMillis += max(0, millis)
    }
    static func recordHRWritebackSkipped() { hrWritebacksSkipped += 1 }

    /// 036/FR-03: write-back passes skipped per feature because the write plan was byte-identical to
    /// the one the last pass saved ("vitals", "sleep", "workouts"). These used to delete + re-save
    /// their whole window per sync.
    private(set) static var writebackSkips: [String: Int] = [:]
    static func recordWritebackSkipped(feature: String) { writebackSkips[feature, default: 0] += 1 }

    /// 036/FR-07: imported workouts — `enriched` paid the route/HR/steps healthd round-trips,
    /// `reused` was answered by the enrichment ledger + stored row instead (was ~4 queries per
    /// workout per sync before the ledger).
    private(set) static var workoutsEnriched = 0
    private(set) static var workoutsReused = 0
    static func recordWorkoutEnriched() { workoutsEnriched += 1 }
    static func recordWorkoutReused() { workoutsReused += 1 }

    /// 036/FR-08: raw-HR reads — `bounded` ran against the persisted high-watermark, the rest
    /// scanned the whole sync window (first run after install/feature only).
    private(set) static var rawHrReads = 0
    private(set) static var rawHrReadsBounded = 0
    static func recordRawHrRead(bounded: Bool) { rawHrReads += 1; if bounded { rawHrReadsBounded += 1 } }

    /// Test seam — the counters are process-lifetime, so a suite needs a way back to zero.
    static func reset() {
        wakes = 0; syncs = 0; coalesced = 0; emptyWakes = 0; syncMillis = 0
        hrWritebacks = 0; hrBucketsSaved = 0; hrWritebacksSkipped = 0
        hrBucketsDeleted = 0; hrWriteMillis = 0
        writebackSkips = [:]
        workoutsEnriched = 0; workoutsReused = 0
        rawHrReads = 0; rawHrReadsBounded = 0
    }

    /// One header line, or nothing at all when the observer path never ran this session.
    ///
    /// Silent-when-unused matters: most logs come from people whose Health sync is off or unauthorized,
    /// and a line of zeros in every one of those would be noise that trains readers to skip the block.
    static func summaryLines() -> [String] {
        var lines: [String] = []
        if wakes > 0 {
            let avg = syncs > 0 ? syncMillis / syncs : 0
            lines.append("Health sync: wakes=\(wakes) synced=\(syncs) coalesced=\(coalesced) "
                         + "empty=\(emptyWakes) avgSyncMs=\(avg)")
        }
        if hrWritebacks > 0 || hrWritebacksSkipped > 0 || !writebackSkips.isEmpty {
            var line = "Health write-back: runs=\(hrWritebacks) hrSaved=\(hrBucketsSaved) "
                + "hrDeleted=\(hrBucketsDeleted) writeMs=\(hrWriteMillis) "
                + "skippedUnchanged=\(hrWritebacksSkipped)"
            if !writebackSkips.isEmpty {
                line += " planSkipped="
                    + writebackSkips.sorted(by: { $0.key < $1.key })
                        .map { "\($0.key):\($0.value)" }.joined(separator: ",")
            }
            lines.append(line)
        }
        if workoutsEnriched + workoutsReused > 0 || rawHrReads > 0 {
            lines.append("Health import: workoutsEnriched=\(workoutsEnriched) "
                         + "workoutsReused=\(workoutsReused) "
                         + "rawHrReads=\(rawHrReads) bounded=\(rawHrReadsBounded)")
        }
        return lines
    }
}
