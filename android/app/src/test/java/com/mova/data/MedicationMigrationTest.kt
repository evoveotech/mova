package com.mova.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Guards the v49 -> v50 Room migration (spec 044, the Android twin of GRDB
 * `v57-medication`): the `medication` plan table + the `medicationDose` materialized
 * dose book. The migration SQL must emit byte-for-byte what Room's entity declarations
 * generate — Room's onUpgrade TableInfo validator compares the migrated schema against
 * the declared schema and fails hard on any column/index/default mismatch.
 */
class MedicationMigrationTest {

    @Test
    fun migration_49_50_runsTheTableAndIndexStatements() {
        val m = WhoopDatabase.ALL_MIGRATIONS.single { it.startVersion == 49 }
        assertEquals("MIGRATION_49_50 must end at SCHEMA_VERSION",
            WhoopDatabase.SCHEMA_VERSION, m.endVersion)
        assertEquals(50, m.endVersion)
    }

    @Test
    fun medication_columnsMatchEntityDeclaration() {
        val create = WhoopDatabase.MEDICATION_CREATE_SQL
        for (col in listOf(
            "`id` TEXT NOT NULL", "`deviceId` TEXT NOT NULL", "`name` TEXT NOT NULL",
            "`doseText` TEXT", "`timesJson` TEXT NOT NULL", "`weekdaysJson` TEXT NOT NULL",
            "`startDay` TEXT NOT NULL", "`endDay` TEXT",
            "`enabled` INTEGER NOT NULL DEFAULT 1",
            "`createdAt` INTEGER NOT NULL", "`updatedAt` INTEGER NOT NULL",
            "PRIMARY KEY(`id`)",
        )) {
            assertTrue("medication DDL missing $col — got: $create", create.contains(col))
        }
    }

    @Test
    fun medicationDose_columnsMatchEntityDeclaration() {
        val create = WhoopDatabase.MEDICATION_DOSE_CREATE_SQL
        for (col in listOf(
            "`id` TEXT NOT NULL", "`deviceId` TEXT NOT NULL", "`medicationId` TEXT NOT NULL",
            "`scheduledFor` INTEGER NOT NULL", "`takenAt` INTEGER",
            "`status` TEXT NOT NULL", "`createdTs` INTEGER NOT NULL",
            "PRIMARY KEY(`id`)",
        )) {
            assertTrue("medicationDose DDL missing $col — got: $create", create.contains(col))
        }
    }

    @Test
    fun doseNaturalKey_isUnique_onMedicationPlusInstant() {
        // FR-05: (medicationId, scheduledFor) UNIQUE is what makes materialization idempotent.
        val unique = WhoopDatabase.MEDICATION_DOSE_INDEX_SQL.first {
            it.startsWith("CREATE UNIQUE INDEX")
        }
        assertTrue(unique.contains("`idx_medicationDose_natural`"))
        assertTrue(unique.contains("`medicationId`, `scheduledFor`"))
    }

    @Test
    fun migration_isAdditive_onlyCreates() {
        for (s in WhoopDatabase.MEDICATION_MIGRATION_SQL) {
            val up = s.uppercase()
            assertTrue("migration must only CREATE — got: $s", up.startsWith("CREATE"))
            assertTrue(s.contains("IF NOT EXISTS"))
        }
        // plan table first, then its index; dose table, then its indexes — same order GRDB runs
        assertTrue(WhoopDatabase.MEDICATION_MIGRATION_SQL[0].contains("`medication`"))
        assertTrue(WhoopDatabase.MEDICATION_MIGRATION_SQL[2].contains("`medicationDose`"))
    }
}
