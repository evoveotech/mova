package com.mova.sync

import android.content.Context
import android.content.SharedPreferences

/**
 * Spec 037 — guided device migration / reinstall restore.
 *
 * A deep pass drains the account's server copy regardless of WHO drives it —
 * sign-in fires it, SyncWorker fires it, a manual "Sync now" fires it. The
 * controller is a singleton, but [SyncWorker] runs its own SyncCoordinator and
 * never touches `restoring`, so the shared snapshot lives in SharedPreferences
 * — the cursor store's precedent: timestamps and row counts are not sensitive —
 * and every deep pass writes it.
 *
 * Swift twin: `Strand/Sync/RestoreProgress.swift` (UserDefaults backend).
 */

/** Point-in-time drain state as persisted. Field meanings match the Swift twin. */
data class RestoreSnapshot(
    val active: Boolean = false,
    val pulled: Int = 0,
    val expected: Int = 0,
    val updatedAtMs: Long = 0,
    val finishedAtMs: Long = 0,
    val lastPulled: Int = 0,
    val lastErrorCount: Int = 0,
    val lastError: String? = null,
) {
    companion object { val EMPTY = RestoreSnapshot() }
}

/**
 * SharedPreferences-backed snapshot writer/reader. All methods are
 * `@Synchronized` — deep pulls fan out across lanes, so `advance` is a locked
 * read-modify-write, not a lost-update race.
 */
class RestoreProgressStore(private val prefs: SharedPreferences) {

    /** Deep pass start. `expected` is the server's reported total row count —
     * 0 means the status fetch didn't happen or failed (indeterminate meter). */
    @Synchronized
    fun begin(expected: Int) {
        prefs.edit()
            .putBoolean(KEY_ACTIVE, true)
            .putInt(KEY_PULLED, 0)
            .putInt(KEY_EXPECTED, expected)
            .putLong(KEY_UPDATED_AT, System.currentTimeMillis())
            .apply()
    }

    /** One pulled page applied. */
    @Synchronized
    fun advance(rows: Int) {
        prefs.edit()
            .putInt(KEY_PULLED, prefs.getInt(KEY_PULLED, 0) + rows)
            .putLong(KEY_UPDATED_AT, System.currentTimeMillis())
            .apply()
    }

    /** Pass end — keeps `pulled`/`expected` so a UI reading between drain end
     * and observation can still show the final count; `active` alone flips. */
    @Synchronized
    fun finish(pulled: Int, errorCount: Int, firstError: String?) {
        prefs.edit()
            .putBoolean(KEY_ACTIVE, false)
            .putLong(KEY_FINISHED_AT, System.currentTimeMillis())
            .putInt(KEY_LAST_PULLED, pulled)
            .putInt(KEY_LAST_ERRORS, errorCount)
            .putString(KEY_LAST_ERROR, firstError)
            .apply()
    }

    @Synchronized
    fun snapshot(): RestoreSnapshot = RestoreSnapshot(
        active = prefs.getBoolean(KEY_ACTIVE, false),
        pulled = prefs.getInt(KEY_PULLED, 0),
        expected = prefs.getInt(KEY_EXPECTED, 0),
        updatedAtMs = prefs.getLong(KEY_UPDATED_AT, 0),
        finishedAtMs = prefs.getLong(KEY_FINISHED_AT, 0),
        lastPulled = prefs.getInt(KEY_LAST_PULLED, 0),
        lastErrorCount = prefs.getInt(KEY_LAST_ERRORS, 0),
        lastError = prefs.getString(KEY_LAST_ERROR, null),
    )

    @Synchronized
    fun clear() = prefs.edit().clear().apply()

    companion object {
        private const val PREFS = "mova_restore_progress"
        private const val KEY_ACTIVE = "active"
        private const val KEY_PULLED = "pulled"
        private const val KEY_EXPECTED = "expected"
        private const val KEY_UPDATED_AT = "updated_at"
        private const val KEY_FINISHED_AT = "finished_at"
        private const val KEY_LAST_PULLED = "last_pulled"
        private const val KEY_LAST_ERRORS = "last_errors"
        private const val KEY_LAST_ERROR = "last_error"

        fun from(context: Context): RestoreProgressStore =
            RestoreProgressStore(context.getSharedPreferences(PREFS, Context.MODE_PRIVATE))
    }
}

/** What a restore surface renders. `expected == 0` under [Running] means the
 * meter is indeterminate; `Done(pulled = 0)` is the "account held nothing"
 * branch, not a failure. Swift twin: `RestorePhase`. */
sealed interface RestorePhase {
    data object Idle : RestorePhase
    data class Running(val pulled: Int, val expected: Int) : RestorePhase
    data class Done(val pulled: Int, val errorCount: Int) : RestorePhase
    data class Failed(val message: String) : RestorePhase
}

/** Snapshot → phase. Pure: identical inputs must classify identically on both
 * platforms (mirrored unit tests pin the case table). `since` scopes the "done"
 * branch to passes that finished after the surface appeared.
 * Swift twin: `RestoreProgressClassifier`. */
object RestoreProgressClassifier {
    /** Drain pages land every few seconds; no `updatedAt` write for this long
     * means the owning pass died — a stale `active` must not pin the UI on
     * "running" forever. Swift twin: `staleAfterSeconds`. */
    const val STALE_AFTER_MS = 120_000L

    fun classify(s: RestoreSnapshot, nowMs: Long, sinceMs: Long): RestorePhase {
        if (s.active && nowMs - s.updatedAtMs < STALE_AFTER_MS) {
            return RestorePhase.Running(pulled = s.pulled, expected = s.expected)
        }
        if (s.finishedAtMs <= 0 || s.finishedAtMs < sinceMs) return RestorePhase.Idle
        if (s.lastPulled == 0 && s.lastErrorCount > 0) {
            return RestorePhase.Failed(message = s.lastError ?: "")
        }
        return RestorePhase.Done(pulled = s.lastPulled, errorCount = s.lastErrorCount)
    }
}
