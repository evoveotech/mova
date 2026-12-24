package com.mova.sync

import androidx.work.PeriodicWorkRequest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.TimeUnit

/** Pins the hosted-sync worker cadence: 30 minutes, matching the iOS
 * `HostedSyncScheduler` timer — and never below WorkManager's 15-minute
 * floor, which would make enqueue throw at runtime. */
class SyncWorkerSchedulerTest {

    @Test
    fun intervalIsThirtyMinutes() {
        assertEquals(30L, SyncWorkerScheduler.INTERVAL_MINUTES)
    }

    @Test
    fun intervalRespectsWorkManagerFloor() {
        assertTrue(
            TimeUnit.MINUTES.toMillis(SyncWorkerScheduler.INTERVAL_MINUTES) >=
                PeriodicWorkRequest.MIN_PERIODIC_INTERVAL_MILLIS,
        )
    }
}
