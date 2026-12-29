package com.mova.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Guards the additive v45 -> v46 Room migration (the `bodyWeightEntry` table, spec 031) — the
 * Android twin of the Swift WhoopStore `v53-body-weight` migration. This environment has no
 * Robolectric / Room-testing, so the migration's SQL is exposed as internal constants
 * ([WhoopDatabase.BODY_WEIGHT_MIGRATION_SQL]) and pinned here to Room's generated-schema shape
 * (labMarker precedent):
 *
 *  - PRIMARY KEY is the single TEXT `id`.
 *  - `note`/`waterMark` are the only nullable columns; everything else is NOT NULL with NO
 *    SQL DEFAULT (a Kotlin construction default never reaches the schema).
 *  - Two indexes byte-for-byte the Swift v53 ones: the UNIQUE natural-key index
 *    (deviceId, takenAt, source) + the (deviceId, takenAt) history index.
 *  - ADDITIVE: only CREATE statements; no ALTER/DROP/DELETE/UPDATE/INSERT on existing tables.
 */
class BodyWeightMigrationTest {

    @Test
    fun migration_isAdditive_onlyCreateStatements() {
        val sql = WhoopDatabase.BODY_WEIGHT_MIGRATION_SQL
        assertEquals("table + 2 indexes", 3, sql.size)
        for (s in sql) {
            val up = s.trimStart().uppercase()
            assertTrue("only CREATE statements allowed, got: $s", up.startsWith("CREATE"))
            for (banned in listOf("DROP ", "ALTER ", "DELETE ", "UPDATE ", "INSERT ")) {
                assertTrue("additive migration must not contain '$banned': $s", !up.contains(banned))
            }
        }
    }

    @Test
    fun migration_createsBodyWeightEntry_withRoomSchemaShape() {
        val create = WhoopDatabase.BODY_WEIGHT_CREATE_SQL

        assertTrue("single-column TEXT primary key", create.contains("PRIMARY KEY(`id`)"))

        // NOT NULL columns (Kotlin non-null, no SQL default).
        for (col in listOf("`id`", "`deviceId`", "`day`", "`source`")) {
            assertTrue("$col must be NOT NULL", create.contains("$col TEXT NOT NULL"))
        }
        assertTrue("`takenAt` must be INTEGER NOT NULL", create.contains("`takenAt` INTEGER NOT NULL"))
        assertTrue("`weightKg` must be REAL NOT NULL", create.contains("`weightKg` REAL NOT NULL"))

        // Nullable columns (Kotlin `?`): declared with the type and NO `NOT NULL`.
        for (nullableText in listOf("`note`", "`waterMark`")) {
            assertTrue(
                "$nullableText is nullable TEXT",
                create.contains("$nullableText TEXT") && !create.contains("$nullableText TEXT NOT NULL"),
            )
        }

        // Column declaration order matches the entity field order (Room contract).
        val order = listOf("`id`", "`deviceId`", "`day`", "`takenAt`", "`weightKg`", "`source`",
                           "`note`", "`waterMark`")
        var last = -1
        for (col in order) {
            val idx = create.indexOf(col)
            assertTrue("$col declared", idx >= 0)
            assertTrue("$col declared in entity order", idx > last)
            last = idx
        }

        // No SQL DEFAULT anywhere (a Kotlin construction default never reaches the schema).
        assertTrue("no SQL DEFAULT in the CREATE TABLE", !create.uppercase().contains("DEFAULT"))
    }

    @Test
    fun migration_createsExactIndexes() {
        assertEquals(
            listOf(
                "CREATE UNIQUE INDEX IF NOT EXISTS `idx_bodyWeightEntry_natural` " +
                    "ON `bodyWeightEntry` (`deviceId`, `takenAt`, `source`)",
                "CREATE INDEX IF NOT EXISTS `idx_bodyWeightEntry_device_takenAt` " +
                    "ON `bodyWeightEntry` (`deviceId`, `takenAt`)",
            ),
            WhoopDatabase.BODY_WEIGHT_INDEX_SQL,
        )
    }

    @Test
    fun migration_versionPair_is45to46() {
        assertEquals(45, WhoopDatabase.MIGRATION_45_46.startVersion)
        assertEquals(46, WhoopDatabase.MIGRATION_45_46.endVersion)
    }
}
