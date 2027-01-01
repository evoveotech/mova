package com.mova.sync

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Spec 036 FR-02 — the light pass's `status()`-gated pull set. An unchanged
 * pass must pull nothing; a status failure must pull everything (the pre-gate
 * behavior, so a wobbling endpoint can never silently starve coverage).
 * Twin of StrandTests `SyncCoordinatorPullGateTests.lightPullTargets*`.
 */
class SyncCoordinatorLightPullTest {

    private val order = listOf("daily_metric", "hr_sample", "event")

    @Test
    fun lightPullTargets_allCaughtUp_pullsNothing() {
        val targets = SyncCoordinator.lightPullTargets(
            order, mapOf("daily_metric" to 100L, "hr_sample" to 200L, "event" to 50L),
        ) { 200L }
        assertEquals(emptyList<String>(), targets)
    }

    @Test
    fun lightPullTargets_newerServerData_pullsOnlyThatTable() {
        val targets = SyncCoordinator.lightPullTargets(
            order, mapOf("daily_metric" to 100L, "hr_sample" to 500L, "event" to 50L),
        ) { 200L }
        assertEquals(listOf("hr_sample"), targets)
    }

    @Test
    fun lightPullTargets_tableAbsentFromStatus_isSkipped() {
        // A table the status payload does not list has lastUpdatedAt 0 — no pull.
        val targets = SyncCoordinator.lightPullTargets(order, emptyMap()) { 200L }
        assertEquals(emptyList<String>(), targets)
    }

    @Test
    fun lightPullTargets_statusFailed_pullsEverything() {
        val targets = SyncCoordinator.lightPullTargets(order, null) { 200L }
        assertEquals(order, targets)
    }
}
