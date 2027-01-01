package com.mova.sync

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * Spec-035 unit tests on the Kotlin twin: catalog completeness against
 * `SyncStreams.ALL` (the drift guard — a new syncable table must land in a
 * stream) plus classifier semantics beyond the oracle literal.
 */
class SyncStreamStatusTest {

    @Test
    fun `catalog covers every syncable table exactly once`() {
        val members = SyncStreamCatalog.all.flatMap { it.tables }
        assertEquals(SyncStreams.ALL.sorted(), members.sorted())
    }

    @Test
    fun `stream ids are unique and tables appear in one stream only`() {
        assertEquals(SyncStreamCatalog.all.size,
            SyncStreamCatalog.all.map { it.id }.toSet().size)
        val members = SyncStreamCatalog.all.flatMap { it.tables }
        assertEquals(members.size, members.toSet().size)
    }

    @Test
    fun `streamIdFor routes member tables and rejects unknowns`() {
        assertEquals("heart", SyncStreamCatalog.streamIdFor("hr_sample"))
        assertEquals("lift", SyncStreamCatalog.streamIdFor("lift_set"))
        assertEquals("system", SyncStreamCatalog.streamIdFor("cursors"))
        assertNull(SyncStreamCatalog.streamIdFor("user_profile"))
    }

    @Test
    fun `errorTable parses coordinator error shapes`() {
        assertEquals("hr_sample",
            SyncStreamClassifier.errorTable("upload:hr_sample:HTTP 429"))
        assertEquals("metric_series",
            SyncStreamClassifier.errorTable("pull:metric_series:quota exceeded: retry later"))
        assertNull(SyncStreamClassifier.errorTable("Profile sync failed"))
        assertNull(SyncStreamClassifier.errorTable(""))
    }

    @Test
    fun `attention keeps lastPulledAt and serverRows for the row`() {
        val s = SyncStreamClassifier.classify("heart", SyncStreamInputs(
            pullHighwater = 42, serverRows = 7, serverUpdatedAt = 99,
            hasPendingUpload = true, error = "pull:hr_sample:boom"))
        assertEquals(SyncStreamState.ATTENTION, s.state)
        assertEquals(42L, s.lastPulledAt)
        assertEquals(7L, s.serverRows)
        assertEquals("pull:hr_sample:boom", s.error)
    }
}
