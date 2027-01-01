package com.mova.sync

import android.content.Context
import com.mova.BuildConfig
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.Data
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import java.util.concurrent.TimeUnit

/**
 * Schedules/cancels the periodic hosted-sync worker. Network-constrained and
 * deferred while the battery is low, on a 30-minute cadence (WorkManager's
 * floor for periodic work is 15 minutes, and the OS batches the wake with
 * other jobs — the pass itself is a few small HTTPS calls, so the radio cost
 * stays negligible); a no-op while signed out because [SyncWorker] exits
 * early when the session isn't configured — but we still cancel on sign-out
 * to keep the queue clean.
 */
object SyncWorkerScheduler {

    /** Cadence for the periodic pass. Mirrors the iOS in-app timer and
     * BGAppRefresh ask (`HostedSyncScheduler` / `HostedSyncBackgroundScheduler`,
     * 30 minutes). Pinned by a unit test against WorkManager's floor. */
    const val INTERVAL_MINUTES = 30L

    /** Initial backoff when a pass returns `Result.retry()`. WorkManager's
     * 30-second default means a persistently failing pass (server 5xx, a
     *  wedged token) spends the whole period cycling radio wakeups that can
     *  only fail again — five minutes catches a genuine blip without that. */
    private const val BACKOFF_MINUTES = 5L

    /** Arms the worker only when a session is configured — the dormant
     * (signed-out) state should not keep a queue entry it would spend on an
     * immediate no-op. Called at process start so installs that signed in
     * before the cadence changed pick the new period up (UPDATE policy
     * replaces the old request). */
    fun scheduleIfConfigured(context: Context) {
        // The demo tier never syncs (synthetic data must not reach the backend): cancel any
        // armed work — e.g. carried over from a full-tier install on the same signing key —
        // rather than leave a request that can only no-op.
        if (BuildConfig.ENABLE_DEMO) {
            cancel(context)
            return
        }
        if (SyncAuthManager(context).isConfigured) schedule(context)
    }

    fun schedule(context: Context) {
        val constraints = Constraints.Builder()
            .setRequiredNetworkType(NetworkType.CONNECTED)
            // The pass is tiny but a radio wakeup isn't free — a low battery
            // defers the sync rather than spending it.
            .setRequiresBatteryNotLow(true)
            .build()
        val request = PeriodicWorkRequestBuilder<SyncWorker>(INTERVAL_MINUTES, TimeUnit.MINUTES)
            .setConstraints(constraints)
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, BACKOFF_MINUTES, TimeUnit.MINUTES)
            .build()
        WorkManager.getInstance(context).enqueueUniquePeriodicWork(
            SyncWorker.WORK_NAME,
            ExistingPeriodicWorkPolicy.UPDATE,
            request,
        )

        // The deep tier, same cadence but gated on external power — the
        // WorkManager twin of iOS's `BGProcessingTaskRequest(requiresExternalPower)`:
        // WorkManager only fires it while charging, which is when the
        // historical backfill drains. Battery passes stay light.
        val deepConstraints = Constraints.Builder()
            .setRequiredNetworkType(NetworkType.CONNECTED)
            .setRequiresCharging(true)
            .build()
        val deepRequest = PeriodicWorkRequestBuilder<SyncWorker>(INTERVAL_MINUTES, TimeUnit.MINUTES)
            .setConstraints(deepConstraints)
            .setInputData(Data.Builder().putBoolean(SyncWorker.KEY_DEEP, true).build())
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, BACKOFF_MINUTES, TimeUnit.MINUTES)
            .build()
        WorkManager.getInstance(context).enqueueUniquePeriodicWork(
            SyncWorker.WORK_NAME_DEEP,
            ExistingPeriodicWorkPolicy.UPDATE,
            deepRequest,
        )
    }

    fun cancel(context: Context) {
        WorkManager.getInstance(context).cancelUniqueWork(SyncWorker.WORK_NAME)
        WorkManager.getInstance(context).cancelUniqueWork(SyncWorker.WORK_NAME_DEEP)
    }
}
