package com.mova.sync

import android.content.Context
import com.mova.BuildConfig
import android.os.BatteryManager
import android.util.Log
import androidx.work.CoroutineWorker
import androidx.work.WorkerParameters

/**
 * WorkManager worker that runs hosted sync in the background. It is strictly
 * opt-in: if [SyncAuthManager.isConfigured] is false, the worker returns
 * success without doing anything (sync is dormant, local-first).
 *
 * Sync runs in an independent background job and must never delay or interfere
 * with the BLE strap sync path (the #1314 precedent). This worker is
 * scheduled separately from any strap-related work and uses its own
 * constraints (network only).
 */
class SyncWorker(
    context: Context,
    params: WorkerParameters,
) : CoroutineWorker(context, params) {

    override suspend fun doWork(): Result {
        // The demo tier must never upload: its store is 120 days of synthetic DemoSeeder
        // rows, and a sign-in there is blocked at the controller. This is the last-line
        // guard — success, not retry, so a somehow-armed pass doesn't cycle wakeups.
        if (BuildConfig.ENABLE_DEMO) {
            Log.d(TAG, "Demo build — hosted sync disabled, skipping")
            return Result.success()
        }
        val auth = SyncAuthManager(applicationContext)
        if (!auth.isConfigured) {
            Log.d(TAG, "Sync not configured — skipping (opt-in, local-first)")
            return Result.success()
        }

        val config = SyncConfig(serverUrl = auth.serverUrl!!)
        val http = SyncHttpClient(auth, config)
        val cursors = SyncCursorStore(applicationContext)
        val local = SyncBridge.getDataSource(applicationContext)
            ?: run {
                Log.w(TAG, "No SyncLocalDataSource registered — skipping")
                return Result.success()
            }
        // Two-tier by power state (Swift twin: `HostedSyncStore.hasExternalPower`):
        // the charging-gated work request carries `deep`, and a regular
        // pass that happens to run while plugged in tiers up too. On
        // battery the pass ships only the newest tail; the historical
        // backfill waits for the charging window.
        val charging =
            (applicationContext.getSystemService(Context.BATTERY_SERVICE) as BatteryManager).isCharging
        val deep = inputData.getBoolean(KEY_DEEP, false) || charging
        // Spec 037 — deep passes publish the shared drain snapshot so an
        // onboarding restore surface can observe a worker-driven drain. The
        // status() fetch is one cheap call for a real expected count; failure
        // leaves expected at 0 (indeterminate meter).
        val expectedRows = if (deep) {
            http.status().getOrNull()?.tables?.sumOf { it.count.toInt() }
        } else null
        val coordinator = SyncCoordinator(
            http, cursors, local,
            e2eDek = auth::e2eDek,
            expectedRows = expectedRows,
            restoreProgress = RestoreProgressStore.from(applicationContext),
        )

        if (!SyncPassGate.tryAcquire()) {
            Log.d(TAG, "Sync pass already in flight — skipping")
            return Result.success()
        }
        return try {
            // §4 of the unified-profile spec: every pull cycle runs the profile
            // lane first — `GET /api/v1/account` refreshes the cached provider
            // list (the chip renders offline from it), then GET → merge → apply
            // → PUT the profile document. Same order as the Swift `syncNow`;
            // best-effort, so a profile failure must not fail or delay the data pass.
            runCatching {
                http.fetchAccount().onSuccess { info ->
                    info.email?.takeIf { it.isNotEmpty() }?.let { auth.userEmail = it }
                    info.displayName?.takeIf { it.isNotEmpty() }?.let { auth.displayName = it }
                    info.emailVerified?.let { auth.emailVerified = it }
                    info.providers?.let { auth.authProviders = it }
                }
            }
            runCatching {
                ProfileSync.syncOnce(http, com.mova.ui.ProfileStore.from(applicationContext), auth)
            }
            val summary = coordinator.syncOnce(deep = deep)
            if (summary.errors.isEmpty()) {
                Log.i(TAG, "Sync complete: uploaded=${summary.uploaded}, pulled=${summary.pulled}")
                Result.success()
            } else {
                Log.w(TAG, "Sync completed with ${summary.errors.size} errors: ${summary.errors}")
                Result.retry()
            }
        } catch (e: Exception) {
            Log.e(TAG, "Sync failed: ${e.message}", e)
            Result.retry()
        } finally {
            SyncPassGate.release()
        }
    }

    companion object {
        const val TAG = "SyncWorker"
        const val WORK_NAME = "mova_hosted_sync"
        /// The charging-gated sibling work request — same cadence, constrained
        /// to external power, and it carries `deep` in its input data.
        const val WORK_NAME_DEEP = "mova_hosted_sync_deep"
        const val KEY_DEEP = "deep"
    }
}

/**
 * Bridge for the app to register its [SyncLocalDataSource] implementation
 * (typically the WhoopRepository). The sync client does not depend on the
 * Room schema directly; the app wires the data source at startup.
 */
object SyncBridge {
    @Volatile
    private var dataSource: SyncLocalDataSource? = null

    fun registerDataSource(ds: SyncLocalDataSource) {
        dataSource = ds
    }

    /** The registered data source, lazily falling back to the generic
     * Room-backed bridge so callers never have to wire anything explicitly. */
    fun getDataSource(context: Context): SyncLocalDataSource? =
        dataSource ?: synchronized(this) {
            dataSource ?: RoomSyncLocalDataSource.create(context).also { dataSource = it }
        }
}
