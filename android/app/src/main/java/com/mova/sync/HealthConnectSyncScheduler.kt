package com.mova.sync

import android.content.Context
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import com.mova.ui.MovaPrefs
import java.util.concurrent.TimeUnit

/**
 * Schedules/cancels the periodic Health Connect background-sync worker (#026). Strictly
 * opt-in, mirroring [SyncWorkerScheduler]'s dormant-state rule: armed only when BOTH
 * auto-sync and the background toggle are on. Carries no network constraint — Health
 * Connect is on-device — just "battery not low". The cadence reuses the user's chosen
 * auto-sync interval (6/12/24 h) so the background lane and the on-open catch-up agree
 * about what "due" means.
 */
object HealthConnectSyncScheduler {

    /**
     * Arm when enabled, cancel otherwise — one entry point so every caller that flips a
     * gate (auto-sync toggle, background toggle, interval change) converges the queue to
     * the same state. Called at process start so an existing schedule picks up the current
     * interval under the UPDATE policy.
     */
    fun apply(context: Context) {
        if (MovaPrefs.hcAutoSync(context) && MovaPrefs.hcBackgroundSync(context)) {
            schedule(context)
        } else {
            cancel(context)
        }
    }

    fun schedule(context: Context) {
        val hours = MovaPrefs.hcSyncHours(context).toLong().coerceAtLeast(1)
        val constraints = Constraints.Builder()
            // The pass is a local read plus a Room write — no radio involved. A low
            // battery still isn't worth spending on a catch-up.
            .setRequiresBatteryNotLow(true)
            .build()
        val request = PeriodicWorkRequestBuilder<HealthConnectSyncWorker>(hours, TimeUnit.HOURS)
            .setConstraints(constraints)
            .build()
        WorkManager.getInstance(context).enqueueUniquePeriodicWork(
            HealthConnectSyncWorker.WORK_NAME,
            ExistingPeriodicWorkPolicy.UPDATE,
            request,
        )
    }

    fun cancel(context: Context) {
        WorkManager.getInstance(context).cancelUniqueWork(HealthConnectSyncWorker.WORK_NAME)
    }
}
