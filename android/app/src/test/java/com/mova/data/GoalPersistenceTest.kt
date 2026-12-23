package com.mova.data

import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.SQLiteMode
import java.time.Instant
import java.time.ZoneId

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
@SQLiteMode(SQLiteMode.Mode.NATIVE)
class GoalPersistenceTest {
    private val context = RuntimeEnvironment.getApplication()
    private val now = Instant.parse("2026-12-11T09:30:00Z")
    private val zone = ZoneId.of("Europe/Berlin")

    @After
    fun closeStore() {
        WhoopDatabase.close()
        context.deleteDatabase(WhoopDatabase.DB_NAME)
    }

    @Test
    fun targetAndTrackingHistorySurviveReopenAndDeletePreservesWorkouts() = runBlocking {
        var db = WhoopDatabase.get(context)
        var store = GoalStore(db)
        val workout = WorkoutRow("my-whoop", now.epochSecond, now.epochSecond + 1800, "Running", "manual")
        db.whoopDao().upsertWorkouts(listOf(workout))
        store.create(3, now, zone)

        val id = store.goals.first().single().goal.id
        store.edit(id, 4, now.plusSeconds(60))
        store.edit(id, 5, now.plusSeconds(120))
        store.setPaused(id, true, now.plusSeconds(180))
        store.setPaused(id, true, now.plusSeconds(240))
        assertTrue(store.goals.first().single().paused)
        store.setPaused(id, false, now.plusSeconds(300))
        store.setPaused(id, false, now.plusSeconds(360))

        val expected = store.goals.first().single()
        assertEquals(listOf(3, 5), expected.targets.sortedBy { it.effectiveAt }.map { it.minimum })
        assertEquals(weekAt(now, zone).end.toEpochMilli(), expected.targets.maxOf { it.effectiveAt })
        assertEquals(2, expected.intervals.size)

        WhoopDatabase.close()
        db = WhoopDatabase.get(context)
        store = GoalStore(db)
        assertEquals(expected, store.goals.first().single())

        store.delete(id)
        assertTrue(store.goals.first().isEmpty())
        assertEquals(1, db.whoopDao().workoutsCount("my-whoop", 0, Long.MAX_VALUE))
    }
}
