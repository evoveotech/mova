package com.mova.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Guards the v47 -> v48 Room migration (spec 036 FR-04, the Android twin of GRDB
 * `v55-sync-drain-index`): a `(synced, ts)` index on every entity that carries the
 * hosted-sync upload flag, so the drain `WHERE synced = 0 ORDER BY ts DESC` in
 * RoomSyncLocalDataSource stops table-scanning the whole stream history. The index
 * is declared on the entities — Room's onUpgrade validator rejects any migrated
 * index absent from the declared @Entity schema — so the migration must emit
 * byte-for-byte the same CREATE INDEX Room generated. The GRDB twin keeps the
 * tighter PARTIAL `WHERE synced = 0` variant; Room annotations cannot express it.
 *
 * The table set is Android's own flagged set (ten entities); iOS's eight live
 * behind GRDB v55, with stepSample/ppgHrSample's `synced` being the
 * `android-orphan-synced-column` divergence.
 */
class SyncDrainIndexMigrationTest {

    @Test
    fun migration_coversEverySyncedTable() {
        val sql = WhoopDatabase.SYNC_DRAIN_INDEX_MIGRATION_SQL
        val expected = listOf(
            "hrSample", "ppgHrSample", "rrInterval", "event", "battery",
            "spo2Sample", "skinTempSample", "stepSample", "respSample", "gravitySample",
        )
        assertEquals("one index per flagged table", expected.size, sql.size)
        for (table in expected) {
            assertTrue(
                "missing drain index for $table",
                sql.any { it.contains("`idx_${table}_syncedDrain`") && it.contains("ON `$table`") },
            )
        }
    }

    @Test
    fun migration_indexesMatchEntityDeclarations() {
        for (s in WhoopDatabase.SYNC_DRAIN_INDEX_MIGRATION_SQL) {
            val up = s.uppercase()
            // Identical to the entity-declared Index(value = ["synced", "ts"]) — Room's
            // onUpgrade TableInfo check fails hard on any column-set mismatch.
            assertTrue("index must cover (synced, ts) — got: $s", up.contains("(`SYNCED`, `TS`)"))
        }
    }

    @Test
    fun migration_isAdditive_onlyCreateIndex() {
        for (s in WhoopDatabase.SYNC_DRAIN_INDEX_MIGRATION_SQL) {
            val up = s.trimStart().uppercase()
            assertTrue("only CREATE INDEX statements allowed, got: $s", up.startsWith("CREATE INDEX"))
            for (banned in listOf("DROP ", "ALTER ", "DELETE ", "UPDATE ", "INSERT ")) {
                assertTrue("additive migration must not contain '$banned': $s", !up.contains(banned))
            }
        }
    }

    @Test
    fun migration_registeredInChain() {
        assertEquals(47, WhoopDatabase.MIGRATION_47_48.startVersion)
        assertEquals(48, WhoopDatabase.MIGRATION_47_48.endVersion)
        assertTrue(WhoopDatabase.ALL_MIGRATIONS.contains(WhoopDatabase.MIGRATION_47_48))
    }
}
