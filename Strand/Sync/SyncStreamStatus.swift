import Foundation

/// Per-stream sync status surface (spec 035): a fixed, ordered catalog that
/// groups every `SyncStreams.all` table into user-facing streams, plus a pure
/// classifier turning per-stream inputs (cursors, the `status()` snapshot,
/// last-pass errors, unsent-row checks) into one display state. Foundation-only,
/// no I/O — this is the Swift⇄Kotlin parity oracle surface.
///
/// Kotlin twin: `android/app/src/main/java/com/mova/sync/SyncStreamStatus.kt` —
/// keep byte-identical; `Tools/SyncStatusOracle` pins the expected stdout for
/// `SyncStreamSwiftOracleTest`. The StrandTests completeness test is what keeps
/// this catalog from drifting out of `SyncStreams.all`.
struct SyncStreamInfo: Equatable {
    let id: String
    let tables: [String]
}

enum SyncStreamCatalog {
    /// Spec §"Stream catalog" — fixed order, every member exactly once.
    static let all: [SyncStreamInfo] = [
        SyncStreamInfo(id: "heart", tables: [
            "hr_sample", "rr_interval", "ppg_hr_sample",
            "ppg_waveform_sample", "ecg_waveform_sample",
        ]),
        SyncStreamInfo(id: "sleep", tables: [
            "sleep_session", "sleep_state_sample", "dismissed_sleep",
        ]),
        SyncStreamInfo(id: "workouts", tables: [
            "workout", "live_session", "dismissed_workout",
        ]),
        SyncStreamInfo(id: "activity", tables: [
            "step_sample", "apple_step_hour", "apple_daily", "gravity_sample",
        ]),
        SyncStreamInfo(id: "vitals", tables: [
            "spo2_sample", "skin_temp_sample", "resp_sample", "battery",
            "v18_aux_sample", "raw_imu_sample", "raw_batch",
        ]),
        SyncStreamInfo(id: "scores", tables: [
            "daily_metric", "metric_series", "score_input_provenance",
        ]),
        SyncStreamInfo(id: "body", tables: [
            "body_weight_entry", "food_entry", "fasting_window",
            "medication", "medication_dose",
        ]),
        SyncStreamInfo(id: "lift", tables: [
            "lift_exercise", "lift_program", "lift_program_item",
            "lift_session", "lift_set",
        ]),
        SyncStreamInfo(id: "devices", tables: [
            "device", "paired_device", "day_ownership", "oura_raw",
        ]),
        SyncStreamInfo(id: "journal", tables: [
            "journal", "lab_marker", "coach_message",
        ]),
        SyncStreamInfo(id: "system", tables: [
            "event", "cursors",
        ]),
    ]

    /// Wire table name → its stream id, or nil when ungrouped (the catalog
    /// completeness test fails the spec before that ships).
    static func streamId(for table: String) -> String? {
        all.first { $0.tables.contains(table) }?.id
    }
}

/// FR-03 display states. `attention` outranks `pending` — a failing table is
/// the thing worth seeing even while the stream is also behind.
enum SyncStreamState: String {
    case synced, pending, attention, neverSynced
}

/// Why a stream sits in `pending` — picks the row's detail line.
enum SyncStreamPendingReason: String {
    /// The server's `lastUpdatedAt` is ahead of our pull highwater — a pull
    /// will land it on the next pass.
    case serverNewer
    /// Unsent local rows/edits exist on a member table.
    case localNewer
}

/// One stream's derived status — everything the UI row renders.
struct SyncStreamStatus: Equatable {
    let id: String
    let state: SyncStreamState
    let pendingReason: SyncStreamPendingReason?
    /// Summed server row count across member tables from the last `status()`
    /// snapshot — nil when no snapshot has landed yet.
    let serverRows: Int64?
    /// Max pull highwater across members (server `server_updated_at` ms;
    /// 0 = never pulled) — the "data pulled through" timestamp.
    let lastPulledAt: Int64
    /// Last-pass error for a member table (verbatim coordinator string,
    /// `"upload:<table>:<diagnostic>"` shape) — shown selectable.
    let error: String?
}

/// The per-stream inputs the platform plumbing gathers — cursors, the
/// `status()` snapshot, last-pass errors, and the local unsent-row check.
/// Platform-neutral so the classifier twin stays pure: how `everSynced` /
/// `hasPendingUpload` are computed may differ per platform (Swift reads
/// mutable dirty-stamps; Android re-uploads mutables every pass), the
/// classifier over them may not.
struct SyncStreamInputs {
    /// Max `getHighwater` across member tables (server `server_updated_at` ms).
    var pullHighwater: Int64 = 0
    /// True when any member table has synced at least once — a non-zero pull
    /// highwater, a non-zero upload watermark, a mutable uploaded-stamp
    /// (Swift), or a completed pass covering the table (Android).
    var everSynced = false
    /// Summed server row count from the last `status()` snapshot; nil = no
    /// snapshot this session.
    var serverRows: Int64? = nil
    /// Max server `lastUpdatedAt` across members; nil = no snapshot.
    var serverUpdatedAt: Int64? = nil
    /// Any member table holds rows/edits the next pass will send.
    var hasPendingUpload = false
    /// Last-pass coordinator error string for a member table.
    var error: String? = nil
}

enum SyncStreamClassifier {
    /// Spec FR-03 — precedence: attention > pending > neverSynced > synced.
    static func classify(id: String, _ i: SyncStreamInputs) -> SyncStreamStatus {
        if let error = i.error {
            return SyncStreamStatus(id: id, state: .attention, pendingReason: nil,
                                    serverRows: i.serverRows, lastPulledAt: i.pullHighwater,
                                    error: error)
        }
        if let serverUpdated = i.serverUpdatedAt, serverUpdated > i.pullHighwater {
            return SyncStreamStatus(id: id, state: .pending, pendingReason: .serverNewer,
                                    serverRows: i.serverRows, lastPulledAt: i.pullHighwater,
                                    error: nil)
        }
        if i.hasPendingUpload {
            return SyncStreamStatus(id: id, state: .pending, pendingReason: .localNewer,
                                    serverRows: i.serverRows, lastPulledAt: i.pullHighwater,
                                    error: nil)
        }
        if !i.everSynced && (i.serverRows ?? 0) == 0 {
            return SyncStreamStatus(id: id, state: .neverSynced, pendingReason: nil,
                                    serverRows: i.serverRows, lastPulledAt: i.pullHighwater,
                                    error: nil)
        }
        return SyncStreamStatus(id: id, state: .synced, pendingReason: nil,
                                serverRows: i.serverRows, lastPulledAt: i.pullHighwater,
                                error: nil)
    }

    /// `SyncSummary.errors` entries are `"upload:<table>:<diag>"`,
    /// `"pull:<table>:<diag>"` or `"hot-pull:<table>:<diag>"` — split out the
    /// table so an error routes to its stream. Unrecognized shapes return nil
    /// (shown nowhere per-stream; the aggregate line still lists them).
    static func errorTable(_ entry: String) -> String? {
        let parts = entry.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0] == "upload" || parts[0] == "pull" || parts[0] == "hot-pull",
              !parts[1].isEmpty else { return nil }
        return String(parts[1])
    }
}
