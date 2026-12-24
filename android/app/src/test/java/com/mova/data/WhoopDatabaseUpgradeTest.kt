package com.mova.data

import androidx.room.Room
import androidx.room.testing.MigrationTestHelper
import androidx.sqlite.db.framework.FrameworkSQLiteOpenHelperFactory
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.util.ReflectionHelpers
import org.robolectric.util.ReflectionHelpers.ClassParameter
import java.nio.file.Files
import java.nio.file.Path
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/**
 * Opens preserved release schemas through the production migration chain (#1803).
 *
 * The structural tests can prove that migration numbers are consecutive, but they cannot prove the
 * SQL produces the entity shape Room expects. That gap once shipped a staging build which crashed
 * every existing install on launch while fresh installs and the whole JVM suite stayed green.
 *
 * Exported schemas under `src/test/resources/roomSchemas` are release inputs, not generated test
 * answers. Starting from `SCHEMA_VERSION - 1` makes an entity edit under an unchanged version fail
 * Room's own identity check; after a legitimate version bump, the new previous-version export becomes
 * the next fixture.
 * Older preserved releases exercise skipped updates with banked rows: schema validation alone
 * cannot detect a missing data migration or an upgrade that discards the wearer's samples.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class WhoopDatabaseUpgradeTest {

    private val databaseName = "mova-room-upgrade-${WhoopDatabase.SCHEMA_VERSION}.db"
    private val previousVersion = WhoopDatabase.SCHEMA_VERSION - 1
    // v39 is the oldest preserved release export. Keep exercising it as newer releases are added:
    // upgrading from only the immediate predecessor misses users who skip an app update.
    private val oldestPreservedVersion = 39
    private val schemaArchive = createSchemaArchive()

    private val instrumentation = InstrumentationRegistry.getInstrumentation().also { instrumentation ->
        val schemaArchive = checkNotNull(System.getProperty("room.migrationAssets")) {
            "room.migrationAssets is not configured by app/build.gradle.kts"
        }
        listOf(instrumentation.context.assets, instrumentation.targetContext.assets).forEach { assets ->
            val cookie = ReflectionHelpers.callInstanceMethod<Int>(
                assets,
                "addAssetPath",
                ClassParameter.from(String::class.java, schemaArchive),
            )
            check(cookie != 0) { "Robolectric could not mount the Room schema test assets" }
        }
    }

    @get:Rule
    val helper = MigrationTestHelper(
        instrumentation,
        WhoopDatabase::class.java,
        emptyList(),
        FrameworkSQLiteOpenHelperFactory(),
    )

    @Test
    fun previousReleasedSchemaOpensThroughTheProductionMigrationChain() {
        helper.createDatabase(databaseName, previousVersion).use { db ->
            db.execSQL(
                "INSERT INTO workout (deviceId, startTs, endTs, sport, source) " +
                    "VALUES ('goal-migration-fixture', 100, 200, 'Running', 'manual')",
            )
        }

        val migrated = Room.databaseBuilder(
            instrumentation.targetContext,
            WhoopDatabase::class.java,
            databaseName,
        )
            .addMigrations(*WhoopDatabase.ALL_MIGRATIONS)
            .allowMainThreadQueries()
            .build()

        try {
            val db = migrated.openHelper.writableDatabase
            db.query("SELECT COUNT(*) FROM workout WHERE deviceId = 'goal-migration-fixture'").use {
                check(it.moveToFirst())
                assertEquals(1, it.getInt(0))
            }
            val cursor = db.query("PRAGMA user_version")
            cursor.use {
                check(it.moveToFirst()) { "PRAGMA user_version returned no row" }
                assertEquals(WhoopDatabase.SCHEMA_VERSION, it.getInt(0))
            }
        } finally {
            migrated.close()
        }
    }

    @Test
    fun skippedReleaseUpgradesPreserveBankedRowsAndApplyDataMigrations() {
        for (version in oldestPreservedVersion until previousVersion) {
            val name = "mova-room-skipped-$version.db"
            helper.createDatabase(name, version).use { db ->
                db.execSQL("INSERT INTO hrSample (deviceId, ts, bpm, synced) VALUES ('strap', 1000, 60, 0), ('strap', 1001, 120, 1)")
                db.execSQL("""INSERT INTO rrInterval (deviceId, ts, rrMs, seq, synced, ord, srcChannel, tsSuspect)
                    VALUES ('strap', 1000, 500, 0, 0, 0, 5, NULL),
                           ('strap', 1000, 800, 1, 1, 1, 5, NULL),
                           ('strap', 1001, 500, 0, 1, 0, 7, NULL)""")
            }

            val migrated = Room.databaseBuilder(
                instrumentation.targetContext,
                WhoopDatabase::class.java,
                name,
            )
                .addMigrations(*WhoopDatabase.ALL_MIGRATIONS)
                .allowMainThreadQueries()
                .build()
            try {
                val db = migrated.openHelper.writableDatabase
                db.query("PRAGMA user_version").use { cursor ->
                    assertTrue(cursor.moveToFirst())
                    assertEquals(WhoopDatabase.SCHEMA_VERSION, cursor.getInt(0))
                }
                db.query("SELECT ts, bpm, synced FROM hrSample WHERE deviceId = 'strap' ORDER BY ts").use { cursor ->
                    assertEquals("v$version HR rows survive the whole upgrade", 2, cursor.count)
                    assertTrue(cursor.moveToNext())
                    assertEquals(1000L, cursor.getLong(0))
                    assertEquals(60, cursor.getInt(1))
                    assertEquals(0, cursor.getInt(2))
                    assertTrue(cursor.moveToNext())
                    assertEquals(1001L, cursor.getLong(0))
                    assertEquals(120, cursor.getInt(1))
                    assertEquals(1, cursor.getInt(2))
                }
                db.query("""SELECT ts, rrMs, seq, synced, ord, srcChannel, tsSuspect
                    FROM rrInterval WHERE deviceId = 'strap' ORDER BY ts, seq""").use { cursor ->
                    assertEquals("v$version R-R rows are marked, never deleted", 3, cursor.count)
                    // The fill-beat mark lands only when the upgrade path runs THROUGH MIGRATION_40_41 —
                    // a database born at v41+ already inserts beats flagged and never re-walks it.
                    val fillMarked = if (version <= 40) 1 else null
                    val expected = listOf(
                        listOf(1000, 500, 0, 0, 0, 5, fillMarked),
                        listOf(1000, 800, 1, 1, 1, 5, null),
                        listOf(1001, 500, 0, 1, 0, 7, null),
                    )
                    for (row in expected) {
                        assertTrue(cursor.moveToNext())
                        for ((column, value) in row.withIndex()) {
                            if (value == null) assertTrue(cursor.isNull(column))
                            else assertEquals(value.toInt(), cursor.getInt(column))
                        }
                    }
                }
            } finally {
                migrated.close()
            }
        }
    }

    @Test
    fun liftImportMigrationKeepsNativeHistoryAndAllowsSameMinuteImports() {
        val name = "mova-workout-import-upgrade.db"
        helper.createDatabase(name, 42).use { db ->
            db.execSQL(
                "INSERT INTO liftSession (id, deviceId, startTs, sport) VALUES ('native', 'local', 60, 'Strength')"
            )
            db.execSQL(
                """
                INSERT INTO liftSet (id, deviceId, sessionId, ord, exercise, setIndex, reps)
                VALUES ('native-set', 'local', 'native', 0, 'Press', 1, 8)
                """.trimIndent()
            )
        }
        helper.runMigrationsAndValidate(name, 43, true, WhoopDatabase.MIGRATION_42_43).use { db ->
            db.setForeignKeyConstraintsEnabled(true)
            db.query("SELECT importKey FROM liftSession").use {
                check(it.moveToFirst())
                assertEquals("", it.getString(0))
            }
            db.query("SELECT reps FROM liftSet").use {
                check(it.moveToFirst())
                assertEquals(8, it.getInt(0))
            }
            db.execSQL(
                """
                INSERT OR IGNORE INTO liftSession (id, deviceId, startTs, sport)
                VALUES ('duplicate', 'local', 60, 'Strength')
                """.trimIndent()
            )
            db.execSQL(
                """
                INSERT INTO liftSession (id, deviceId, startTs, sport, importKey) VALUES
                    ('first', 'local', 60, 'Strength', 'first-key'),
                    ('second', 'local', 60, 'Strength', 'second-key')
                """.trimIndent()
            )
            db.execSQL(
                """
                INSERT INTO liftImportSession VALUES
                    ('first', 'alpha_progression', 'Demo', '2025-02-03 8:05', 'Europe/Berlin', 3600, 0)
                """.trimIndent()
            )
            db.execSQL(
                "INSERT INTO liftImportExercise (sessionId, ord, heading) VALUES ('first', 0, 'Custom press')"
            )
            db.execSQL(
                """
                INSERT INTO liftSet (id, deviceId, sessionId, ord, exercise, setIndex, importExerciseOrd)
                VALUES ('first-set', 'local', 'first', 0, 'Custom press', 1, 0)
                """.trimIndent()
            )
            db.execSQL("INSERT INTO liftImportLoad (setId, valueText, unit) VALUES ('first-set', '+0', 'kg')")
            db.query("SELECT COUNT(*) FROM liftSession").use {
                check(it.moveToFirst())
                assertEquals(3, it.getInt(0))
            }
            db.execSQL("DELETE FROM liftSet WHERE id = 'first-set'")
            db.execSQL("DELETE FROM liftSession WHERE id = 'first'")
            for (table in listOf("liftImportLoad", "liftImportExercise", "liftImportSession")) {
                db.query("SELECT COUNT(*) FROM $table").use {
                    check(it.moveToFirst())
                    assertEquals(0, it.getInt(0))
                }
            }
        }
    }

    @Test
    fun bothVersion43HistoriesUpgradeWithoutLosingTheirRows() {
        for (goalsOnly in listOf(false, true)) {
            val name = "mova-v43-reconciliation-$goalsOnly.db"
            val context = instrumentation.targetContext
            context.deleteDatabase(name)
            try {
                helper.createDatabase(name, if (goalsOnly) 42 else 43).use { db ->
                    db.execSQL(
                        "INSERT INTO liftSession (id, deviceId, startTs, endTs, sport) " +
                            "VALUES ('original', 'local', 60, 120, 'Strength')",
                    )
                    if (goalsOnly) {
                        WhoopDatabase.createWorkoutGoalTables(db)
                        db.execSQL("INSERT INTO workoutGoal (id, createdAt, zoneId) VALUES (9, 100, 'Europe/Berlin')")
                        db.execSQL("INSERT INTO workoutGoalTarget VALUES (9, 100, 4)")
                        db.execSQL("INSERT INTO workoutGoalInterval VALUES (9, 100, 200)")
                        db.version = 43
                    } else {
                        db.execSQL("UPDATE liftSession SET importKey = 'fixture' WHERE id = 'original'")
                        db.execSQL(
                            "INSERT INTO liftImportSession VALUES " +
                                "('original', 'alpha_progression', 'Imported', '2025-02-03 8:05', 'Europe/Berlin', 3600, 0)",
                        )
                    }
                }
                val migrated = Room.databaseBuilder(context, WhoopDatabase::class.java, name)
                    .addMigrations(*WhoopDatabase.ALL_MIGRATIONS).build()
                try {
                    val db = migrated.openHelper.writableDatabase
                    db.query("SELECT importKey FROM liftSession WHERE id = 'original'").use {
                        check(it.moveToFirst())
                        assertEquals(if (goalsOnly) "" else "fixture", it.getString(0))
                    }
                    val checks = mapOf(
                        "SELECT COUNT(*) FROM liftImportSession" to if (goalsOnly) 0 else 1,
                        "SELECT COUNT(*) FROM workoutGoal" to if (goalsOnly) 1 else 0,
                        "SELECT COUNT(*) FROM liftPlan" to 0,
                    )
                    for ((sql, expected) in checks) {
                        db.query(sql).use {
                            check(it.moveToFirst())
                            assertEquals(expected, it.getInt(0))
                        }
                    }
                    if (goalsOnly) {
                        db.query(
                            "SELECT target.minimum, interval.endedAt FROM workoutGoalTarget target " +
                                "JOIN workoutGoalInterval interval ON interval.goalId = target.goalId WHERE target.goalId = 9",
                        ).use {
                            check(it.moveToFirst())
                            assertEquals(4, it.getInt(0))
                            assertEquals(200, it.getInt(1))
                        }
                    }
                } finally {
                    migrated.close()
                }
            } finally {
                context.deleteDatabase(name)
            }
        }
    }

    /** A version bump is not complete until its exact Room export is preserved for the next upgrade. */
    @Test
    fun currentGeneratedSchemaIsCommitted() {
        val asset = "${WhoopDatabase::class.java.canonicalName}/${WhoopDatabase.SCHEMA_VERSION}.json"
        val committed = checkNotNull(javaClass.classLoader?.getResourceAsStream("roomSchemas/$asset")) {
            "committed Room schema missing: roomSchemas/$asset"
        }.use { it.readBytes() }
        val generatedRoot = checkNotNull(System.getProperty("room.schemaLocation")) {
            "room.schemaLocation is not configured by app/build.gradle.kts"
        }
        val generated = Files.readAllBytes(Path.of(generatedRoot).resolve(asset))

        assertArrayEquals(
            "The committed v${WhoopDatabase.SCHEMA_VERSION} schema must exactly match Room's export",
            generated,
            committed,
        )
    }

    @After
    fun removeSchemaArchive() {
        Files.deleteIfExists(schemaArchive)
    }

    /** Robolectric's AssetManager mounts archives, while Gradle keeps these fixtures as JVM resources. */
    private fun createSchemaArchive(): Path =
        Files.createTempFile("mova-room-schemas-", ".zip").also { archive ->
            archive.toFile().deleteOnExit()
            ZipOutputStream(Files.newOutputStream(archive)).use { zip ->
                for (version in oldestPreservedVersion..WhoopDatabase.SCHEMA_VERSION) {
                    val asset = "${WhoopDatabase::class.java.canonicalName}/$version.json"
                    val resource = "roomSchemas/$asset"
                    val input = checkNotNull(javaClass.classLoader?.getResourceAsStream(resource)) {
                        "committed Room schema missing: $resource"
                    }
                    input.use {
                        // addAssetPath treats the archive like an APK, whose visible asset root is
                        // the `assets/` directory rather than the archive root.
                        zip.putNextEntry(ZipEntry("assets/$asset"))
                        it.copyTo(zip)
                        zip.closeEntry()
                    }
                }
            }
        }
}
