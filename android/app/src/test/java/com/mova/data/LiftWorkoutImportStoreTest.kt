package com.mova.data

import androidx.room.Room
import androidx.test.platform.app.InstrumentationRegistry
import com.mova.ingest.AlphaWorkoutCsv
import com.mova.ingest.alphaWorkoutFixture
import java.time.ZoneId
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class LiftWorkoutImportStoreTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val workouts = AlphaWorkoutCsv.parse(alphaWorkoutFixture(), ZoneId.of("Europe/Berlin")).workouts

    private inline fun withDatabase(db: WhoopDatabase, block: (WhoopDatabase) -> Unit) {
        try {
            block(db)
        } finally {
            db.close()
        }
    }

    @Test
    fun previewIsReadOnlyAndConcurrentConfirmationWritesOnce() = runBlocking {
        withDatabase(Room.inMemoryDatabaseBuilder(context, WhoopDatabase::class.java).build()) { db ->
            val store = LiftWorkoutImportStore(db)
            val preview = store.preview(workouts)
            assertEquals(2, preview.add.size)
            assertTrue(store.history().first().isEmpty())

            val one = async { store.save(preview) }
            val two = async { store.save(preview) }
            assertEquals(2, one.await().add.size + two.await().add.size)

            val history = store.history().first()
            assertEquals(listOf("Sample upper", "Sample lower"), history.map { it.title })
            assertTrue(history.all { it.source == "alpha_progression" })
            val detail = store.detail(history.first().sessionId)
            assertEquals(2580L, detail.durationSeconds)
            assertEquals(listOf(0, 0, 1), detail.sets.map { it.importExerciseOrd })
            assertEquals(listOf("12,5", "+5", "+0"), detail.sets.map { detail.loads[it.id]?.valueText })
            assertTrue(detail.loads.values.all { it.unit == "kg" })
            val reimport = store.preview(workouts)
            assertEquals(2, reimport.duplicates)
            assertTrue(reimport.add.isEmpty())
        }
    }

    @Test
    fun failureRollsBackAllRowsAndSuccessSurvivesReopening() = runBlocking {
        val name = "alpha-workout-import-test.db"
        context.deleteDatabase(name)
        try {
            withDatabase(Room.databaseBuilder(context, WhoopDatabase::class.java, name).build()) { db ->
                val store = LiftWorkoutImportStore(db)
                val sql = db.openHelper.writableDatabase
                sql.execSQL(
                    """
                    CREATE TRIGGER reject_lift_load BEFORE INSERT ON liftImportLoad
                    BEGIN SELECT RAISE(ABORT, 'test failure'); END
                    """.trimIndent()
                )
                assertTrue(runCatching { store.save(store.preview(workouts)) }.isFailure)
                assertTrue(store.history().first().isEmpty())
                assertEquals(2, store.preview(workouts).add.size)
                for (table in listOf("liftSession", "liftSet", "liftImportExercise", "liftImportLoad")) {
                    sql.query("SELECT COUNT(*) FROM $table").use {
                        check(it.moveToFirst())
                        assertEquals(0, it.getInt(0))
                    }
                }
                sql.execSQL("DROP TRIGGER reject_lift_load")
                assertEquals(2, store.save(store.preview(workouts)).add.size)
            }
            withDatabase(Room.databaseBuilder(context, WhoopDatabase::class.java, name).build()) { db ->
                val store = LiftWorkoutImportStore(db)
                assertEquals(2, store.history().first().size)
                assertEquals(2, store.preview(workouts).duplicates)
            }
        } finally {
            context.deleteDatabase(name)
        }
    }
}
