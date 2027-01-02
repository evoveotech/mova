package com.mova.sync

/**
 * Per-stream sync status surface (spec 035): a fixed, ordered catalog that
 * groups every `SyncStreams.ALL` table into user-facing streams, plus a pure
 * classifier turning per-stream inputs (cursors, the `status()` snapshot,
 * last-pass errors, unsent-row checks) into one display state. No I/O — this
 * is the Swift⇄Kotlin parity oracle surface.
 *
 * Swift twin: `Strand/Sync/SyncStreamStatus.swift` — keep byte-identical;
 * `Tools/SyncStatusOracle` stdout is pasted verbatim into
 * `SyncStreamSwiftOracleTest`. The Android catalog-completeness test is what
 * keeps this catalog from drifting out of `SyncStreams.ALL`.
 */
data class SyncStreamInfo(val id: String, val tables: List<String>)

object SyncStreamCatalog {
    /** Spec §"Stream catalog" — fixed order, every member exactly once. */
    val all: List<SyncStreamInfo> = listOf(
        SyncStreamInfo("heart", listOf(
            "hr_sample", "rr_interval", "ppg_hr_sample",
            "ppg_waveform_sample", "ecg_waveform_sample",
        )),
        SyncStreamInfo("sleep", listOf(
            "sleep_session", "sleep_state_sample", "dismissed_sleep",
        )),
        SyncStreamInfo("workouts", listOf(
            "workout", "live_session", "dismissed_workout",
        )),
        SyncStreamInfo("activity", listOf(
            "step_sample", "apple_step_hour", "apple_daily", "gravity_sample",
        )),
        SyncStreamInfo("vitals", listOf(
            "spo2_sample", "skin_temp_sample", "resp_sample", "battery",
            "v18_aux_sample", "raw_imu_sample", "raw_batch",
        )),
        SyncStreamInfo("scores", listOf(
            "daily_metric", "metric_series", "score_input_provenance",
        )),
        SyncStreamInfo("body", listOf(
            "body_weight_entry", "food_entry", "fasting_window",
            "medication", "medication_dose",
        )),
        SyncStreamInfo("lift", listOf(
            "lift_exercise", "lift_program", "lift_program_item",
            "lift_session", "lift_set",
        )),
        SyncStreamInfo("devices", listOf(
            "device", "paired_device", "day_ownership", "oura_raw",
        )),
        SyncStreamInfo("journal", listOf(
            "journal", "lab_marker", "coach_message",
        )),
        SyncStreamInfo("system", listOf(
            "event", "cursors",
        )),
    )

    /** Wire table name → its stream id, or null when ungrouped (the catalog
     * completeness test fails the spec before that ships). */
    fun streamIdFor(table: String): String? =
        all.firstOrNull { table in it.tables }?.id
}

/** FR-03 display states. `attention` outranks `pending` — a failing table is
 * the thing worth seeing even while the stream is also behind. */
enum class SyncStreamState { SYNCED, PENDING, ATTENTION, NEVER_SYNCED }

/** Why a stream sits in `pending` — picks the row's detail line. */
enum class SyncStreamPendingReason {
    /** The server's `lastUpdatedAt` is ahead of our pull highwater — a pull
     * will land it on the next pass. */
    SERVER_NEWER,
    /** Unsent local rows/edits exist on a member table. */
    LOCAL_NEWER,
}

/** One stream's derived status — everything the UI row renders. */
data class SyncStreamStatus(
    val id: String,
    val state: SyncStreamState,
    val pendingReason: SyncStreamPendingReason?,
    /** Summed server row count across member tables from the last `status()`
     * snapshot — null when no snapshot has landed yet. */
    val serverRows: Long?,
    /** Max pull highwater across members (server `server_updated_at` ms;
     * 0 = never pulled) — the "data pulled through" timestamp. */
    val lastPulledAt: Long,
    /** Last-pass error for a member table (verbatim coordinator string,
     * `"upload:<table>:<diagnostic>"` shape) — shown selectable. */
    val error: String?,
)

/** The per-stream inputs the platform plumbing gathers — cursors, the
 * `status()` snapshot, last-pass errors, and the local unsent-row check.
 * Platform-neutral so the classifier twin stays pure: how `everSynced` /
 * `hasPendingUpload` are computed may differ per platform (Swift reads
 * mutable dirty-stamps; Android re-uploads mutables every pass), the
 * classifier over them may not. */
data class SyncStreamInputs(
    /** Max `getHighwater` across member tables (server `server_updated_at` ms). */
    var pullHighwater: Long = 0,
    /** True when any member table has synced at least once — a non-zero pull
     * highwater, a non-zero upload watermark, a mutable uploaded-stamp
     * (Swift), or a completed pass covering the table (Android). */
    var everSynced: Boolean = false,
    /** Summed server row count from the last `status()` snapshot; null = no
     * snapshot this session. */
    var serverRows: Long? = null,
    /** Max server `lastUpdatedAt` across members; null = no snapshot. */
    var serverUpdatedAt: Long? = null,
    /** Any member table holds rows/edits the next pass will send. */
    var hasPendingUpload: Boolean = false,
    /** Last-pass coordinator error string for a member table. */
    var error: String? = null,
)

object SyncStreamClassifier {
    /** Spec FR-03 — precedence: attention > pending > neverSynced > synced. */
    fun classify(id: String, i: SyncStreamInputs): SyncStreamStatus {
        i.error?.let {
            return SyncStreamStatus(id, SyncStreamState.ATTENTION, null,
                i.serverRows, i.pullHighwater, it)
        }
        val serverUpdated = i.serverUpdatedAt
        if (serverUpdated != null && serverUpdated > i.pullHighwater) {
            return SyncStreamStatus(id, SyncStreamState.PENDING,
                SyncStreamPendingReason.SERVER_NEWER,
                i.serverRows, i.pullHighwater, null)
        }
        if (i.hasPendingUpload) {
            return SyncStreamStatus(id, SyncStreamState.PENDING,
                SyncStreamPendingReason.LOCAL_NEWER,
                i.serverRows, i.pullHighwater, null)
        }
        if (!i.everSynced && (i.serverRows ?: 0) == 0L) {
            return SyncStreamStatus(id, SyncStreamState.NEVER_SYNCED, null,
                i.serverRows, i.pullHighwater, null)
        }
        return SyncStreamStatus(id, SyncStreamState.SYNCED, null,
            i.serverRows, i.pullHighwater, null)
    }

    /** `SyncSummary.errors` entries are `"upload:<table>:<diag>"`,
     * `"pull:<table>:<diag>"` or `"hot-pull:<table>:<diag>"` — split out the
     * table so an error routes to its stream. Unrecognized shapes return null
     * (shown nowhere per-stream; the aggregate line still lists them). */
    fun errorTable(entry: String): String? {
        val first = entry.indexOf(':')
        if (first <= 0) return null
        val dir = entry.substring(0, first)
        if (dir != "upload" && dir != "pull" && dir != "hot-pull") return null
        val rest = entry.substring(first + 1)
        val second = rest.indexOf(':')
        if (second <= 0) return null
        return rest.substring(0, second)
    }
}
