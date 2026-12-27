package com.mova.sync

import android.content.Context
import android.util.Log
import androidx.health.connect.client.HealthConnectClient
import androidx.work.CoroutineWorker
import androidx.work.WorkerParameters
import com.mova.MovaApplication
import com.mova.ingest.HealthConnectImporter
import com.mova.ui.MovaPrefs
import com.mova.ui.ProfileStore

/**
 * Periodic opt-in Health Connect read while the app is closed (#026) — the Android
 * analogue of iOS's HealthKit hourly background delivery (`HKObserverQuery` +
 * `enableBackgroundDelivery`). Runs [HealthConnectImporter.import], which itself narrows
 * to changed days via the changes token, so a routine pass is cheap.
 *
 * Three hard gates are checked INSIDE the worker rather than relying on the schedule being
 * current: auto-sync on, the background toggle on, and READ_HEALTH_DATA_IN_BACKGROUND still
 * granted. Each no-ops quietly — a stale queue entry must never crash, retry loudly, or
 * read health data the user has rescinded access to.
 *
 * Unlike [SyncWorker] this needs NO network constraint: Health Connect lives on-device.
 * A low battery still defers the pass.
 */
class HealthConnectSyncWorker(
    context: Context,
    params: WorkerParameters,
) : CoroutineWorker(context, params) {

    override suspend fun doWork(): Result {
        if (!MovaPrefs.hcAutoSync(applicationContext) ||
            !MovaPrefs.hcBackgroundSync(applicationContext)
        ) {
            return Result.success()
        }
        if (HealthConnectImporter.sdkStatus(applicationContext) !=
            HealthConnectClient.SDK_AVAILABLE
        ) {
            return Result.success()
        }
        val granted = try {
            HealthConnectImporter.client(applicationContext)
                .permissionController.getGrantedPermissions()
        } catch (e: Exception) {
            return Result.success()
        }
        if (HealthConnectImporter.BACKGROUND_PERMISSION !in granted) {
            // The toggle can outlive the grant — a revoked permission is a quiet skip, not a
            // crash or a retry loop. The Data Sources toggle re-checks the grant on open.
            Log.d(TAG, "Background health-data permission not granted — skipping")
            return Result.success()
        }

        val app = applicationContext as? MovaApplication ?: return Result.success()
        return try {
            val summary = HealthConnectImporter.import(
                applicationContext,
                app.repository,
                ProfileStore.from(applicationContext).heightCm,
                app.deviceRegistry,
            )
            MovaPrefs.setHcLastSync(applicationContext, System.currentTimeMillis())
            Log.i(TAG, "Background Health Connect sync ran: ${summary.counts}")
            // A failure summary (permission revoked mid-run, provider error) isn't retried:
            // the next scheduled pass is the retry — this job's own cadence IS the backoff.
            Result.success()
        } catch (e: Exception) {
            Log.w(TAG, "Background Health Connect sync failed: ${e.message}")
            Result.retry()
        }
    }

    companion object {
        const val TAG = "HcSyncWorker"
        const val WORK_NAME = "mova_health_connect_sync"
    }
}
