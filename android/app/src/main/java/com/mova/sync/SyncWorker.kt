package com.mova.sync

import android.content.Context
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
        val coordinator = SyncCoordinator(http, cursors, local)

        if (!SyncPassGate.tryAcquire()) {
            Log.d(TAG, "Sync pass already in flight — skipping")
            return Result.success()
        }
        return try {
            val summary = coordinator.syncOnce()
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
