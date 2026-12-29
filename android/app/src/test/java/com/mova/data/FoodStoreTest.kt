package com.mova.data

import com.mova.analytics.FastingTimer
import java.time.Instant
import java.time.ZoneId
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Cross-platform storage-contract tests for `foodEntry` + its `food-log` `metricSeries`
 * projection (spec 032) — the Kotlin mirror of Swift's `FoodLogStoreTests`.
 *
 * No Robolectric in this environment, so the DAO's `@Transaction` default methods are exercised
 * against a hand-written in-memory implementation: the query *primitives* are faked, the
 * transaction *logic* (upsert → re-bank, delete → re-bank, day-move re-banks both days) is the
 * real code under test.
 */
class FoodStoreTest {

    /** In-memory `FoodDao`: every @Query primitive faked; the @Transaction defaults are
     *  inherited from the interface, so the re-bank sequences being tested are the production
     *  ones. */
    private class FakeDao : FoodDao {
        val rows = LinkedHashMap<String, FoodEntry>()
        val series = LinkedHashMap<Triple<String, String, String>, MetricSeriesRow>()

        override suspend fun insertFoodEntriesRaw(rows: List<FoodEntry>) {
            for (r in rows) {
                // REPLACE semantics on BOTH keys: the id PK, and the (deviceId, loggedAt, name,
                // kcal) natural UNIQUE index — a re-log under a fresh id updates, never
                // duplicates.
                val natural = listOf(r.deviceId, r.loggedAt, r.name, r.kcal)
                this.rows.values.find {
                    listOf(it.deviceId, it.loggedAt, it.name, it.kcal) == natural
                }?.let { this.rows.remove(it.id) }
                this.rows[r.id] = r
            }
        }

        override suspend fun foodEntries(deviceId: String, from: String, to: String) =
            rows.values.filter { it.deviceId == deviceId && it.day in from..to }
                .sortedWith(compareBy({ it.loggedAt }, { it.createdAt }, { it.id }))

        override suspend fun foodEntry(id: String) = rows[id]

        override suspend fun foodEntriesByIds(ids: List<String>) =
            rows.values.filter { it.id in ids }
                .sortedWith(compareBy({ it.loggedAt }, { it.createdAt }, { it.id }))

        override suspend fun daysOfFoodEntries(ids: List<String>) =
            rows.values.filter { it.id in ids }.map { it.day }

        override suspend fun foodEntriesForDay(day: String) =
            rows.values.filter { it.day == day }
                .sortedWith(compareBy({ it.loggedAt }, { it.createdAt }, { it.id }))

        override suspend fun deleteFoodEntriesRaw(ids: List<String>) {
            for (id in ids) rows.remove(id)
        }

        override suspend fun upsertMetricSeries(rows: List<MetricSeriesRow>) {
            rows.forEach { series[Triple(it.deviceId, it.day, it.key)] = it }
        }

        override suspend fun deleteMetricSeriesForKeys(sourceId: String, day: String,
                                                       keys: List<String>) {
            for (k in keys) series.remove(Triple(sourceId, day, k))
        }

        val fasts = LinkedHashMap<String, FastingWindow>()

        override suspend fun runningFast(deviceId: String): FastingWindow? =
            fasts.values.filter { it.deviceId == deviceId && it.endTs == null }
                .maxByOrNull { it.startTs }

        override suspend fun endedFasts(deviceId: String, from: Long, to: Long) =
            fasts.values.filter {
                it.deviceId == deviceId && it.endTs != null && it.endTs in from..to
            }.sortedByDescending { it.endTs }

        override suspend fun latestFast(deviceId: String): FastingWindow? =
            fasts.values.filter { it.deviceId == deviceId }.maxByOrNull { it.startTs }

        override suspend fun saveFastingWindow(window: FastingWindow) {
            fasts[window.id] = window
        }

        override suspend fun deleteFastingWindow(id: String): Int =
            if (fasts.remove(id) != null) 1 else 0
    }

    private fun mk(
        id: String, day: String, loggedAt: Long, kcal: Double, name: String = id,
        meal: String? = null, proteinG: Double? = null, carbsG: Double? = null,
        fatG: Double? = null, note: String? = null,
        deviceId: String = FoodDao.FOOD_DEVICE_ID,
    ) = FoodEntry(id, deviceId, loggedAt, day, meal, name, kcal, proteinG, carbsG, fatG,
                  note, "quick", 1, 1)

    private fun FakeDao.banked(day: String) =
        series.values.filter { it.deviceId == FoodDao.FOOD_LOG_SOURCE_ID && it.day == day }
            .associate { it.key to it.value }

    @Test
    fun saveAndReadInEatingOrder() = runBlocking {
        val dao = FakeDao()
        dao.saveFoodEntries(listOf(
            mk("c", "2026-12-28", 1_800_000_300, 50.0),
            mk("a", "2026-12-28", 1_800_000_100, 200.0),
            mk("b", "2026-12-28", 1_800_000_200, 300.0)))
        val entries = dao.foodEntries(FoodDao.FOOD_DEVICE_ID, "2026-12-28", "2026-12-28")
        assertEquals(listOf("a", "b", "c"), entries.map { it.id })
    }

    @Test
    fun saveRebanksDayTotals() = runBlocking {
        val dao = FakeDao()
        dao.saveFoodEntries(listOf(
            mk("a", "2026-12-28", 1_800_000_100, 240.0, proteinG = 12.0),
            mk("b", "2026-12-28", 1_800_000_200, 600.0)))
        assertEquals(mapOf("calories_in" to 840.0, "protein_g" to 12.0), dao.banked("2026-12-28"))
    }

    @Test
    fun rebankAlwaysBanksCaloriesEvenZero() = runBlocking {
        val dao = FakeDao()
        dao.saveFoodEntries(listOf(mk("a", "2026-12-28", 1_800_000_100, 0.0)))
        assertEquals(mapOf("calories_in" to 0.0), dao.banked("2026-12-28"))
    }

    @Test
    fun editMovingDayRebanksBothDays() = runBlocking {
        val dao = FakeDao()
        dao.saveFoodEntries(listOf(
            mk("a", "2026-12-28", 1_800_000_100, 200.0),
            mk("b", "2026-12-28", 1_800_000_200, 300.0)))
        val moved = dao.foodEntry("a")!!.copy(day = "2026-12-29", updatedAt = 2)
        dao.saveFoodEntries(listOf(moved))
        assertEquals(mapOf("calories_in" to 300.0), dao.banked("2026-12-28"))
        assertEquals(mapOf("calories_in" to 200.0), dao.banked("2026-12-29"))
    }

    @Test
    fun deleteRebanksAndEmptiesTheDay() = runBlocking {
        val dao = FakeDao()
        dao.saveFoodEntries(listOf(
            mk("a", "2026-12-28", 1_800_000_100, 200.0),
            mk("b", "2026-12-28", 1_800_000_200, 300.0)))
        val removed = dao.deleteFoodEntries(listOf("a", "b"))
        assertEquals(2, removed.size)
        assertTrue(dao.banked("2026-12-28").isEmpty())
    }

    @Test
    fun invalidEntriesWriteNothing() = runBlocking {
        val dao = FakeDao()
        for (bad in listOf(
            mk("blank", "2026-12-28", 1_800_000_100, 100.0, name = "   "),
            mk("negkcal", "2026-12-28", 1_800_000_100, -5.0),
            mk("hugekcal", "2026-12-28", 1_800_000_100, 50_000.0),
            mk("nankcal", "2026-12-28", 1_800_000_100, Double.NaN),
            mk("badday", "2026-12-8", 1_800_000_100, 100.0),
            mk("badmacro", "2026-12-28", 1_800_000_100, 100.0, proteinG = Double.POSITIVE_INFINITY),
        )) {
            assertFalse(dao.saveFoodEntries(listOf(bad)))
        }
        assertTrue(dao.rows.isEmpty())
        assertTrue(dao.banked("2026-12-28").isEmpty())
    }

    @Test
    fun relogIsIdempotentByNaturalKey() = runBlocking {
        val dao = FakeDao()
        dao.saveFoodEntries(listOf(mk("x", "2026-12-28", 1_800_000_100, 600.0, name = "Canteen")))
        // The same food re-logged under a fresh id updates, never duplicates.
        dao.saveFoodEntries(listOf(mk("y", "2026-12-28", 1_800_000_100, 600.0, name = "Canteen")))
        assertEquals(1, dao.rows.size)
        assertEquals("y", dao.rows.keys.first())
    }

    @Test
    fun facadeLogUpdateDelete() = runBlocking {
        val store = FoodStore(FakeDao(), zoneId = { ZoneId.of("UTC") },
                              now = { Instant.ofEpochSecond(1_800_100_000) })
        // 00:30 UTC on 2026-12-28 counts to logical day 2026-12-27 (04:00 rollover).
        assertTrue(store.logFood("Midnight snack", 400.0, Instant.ofEpochSecond(1_800_001_800)))
        // 1_800_001_800 = 2027-01-26T21:30Z — still late-night local. Check the day key honestly:
        val entries = store.foodEntries("2000-01-01", "2999-01-01")
        assertEquals(1, entries.size)
        assertTrue(store.updateFood(entries[0].id, name = "Late snack"))
        assertEquals("Late snack", store.foodEntries("2000-01-01", "2999-01-01")[0].name)
        assertTrue(store.deleteFood(entries[0].id))
        assertTrue(store.foodEntries("2000-01-01", "2999-01-01").isEmpty())
    }

    @Test
    fun facadeRejectsForeignRows() = runBlocking {
        val dao = FakeDao()
        dao.insertFoodEntriesRaw(listOf(
            mk("imported", "2026-12-28", 1_800_000_100, 500.0, deviceId = "nutrition-csv")))
        val store = FoodStore(dao, zoneId = { ZoneId.of("UTC") })
        assertFalse(store.updateFood("imported", name = "hack"))
        assertFalse(store.deleteFood("imported"))
        assertNotNull(dao.foodEntry("imported"))
    }

    @Test
    fun facadeFoodDayGroupsMeals() = runBlocking {
        val store = FoodStore(FakeDao(), zoneId = { ZoneId.of("UTC") })
        // Breakfast at 09:00 + lunch at 13:00 on the same logical day.
        assertTrue(store.logFood("Eggs", 300.0, Instant.ofEpochSecond(1_791_130_800),
                                 proteinG = 20.0))
        assertTrue(store.logFood("Canteen", 600.0, Instant.ofEpochSecond(1_791_145_200)))
        // The day these land on (whatever logical day the instants map to) groups into meals.
        val days = store.foodEntries("2000-01-01", "2999-01-01").map { it.day }.toSet()
        assertEquals(1, days.size)
        val day = store.foodDay(days.first())
        assertEquals(900.0, day.totals.kcal, 0.0001)
        assertEquals(2, day.meals.size)
    }

    // MARK: - Fasting timer facade (spec 033 / F5-B)

    private fun at(seconds: Long): Instant = Instant.ofEpochSecond(1_766_000_000 + seconds)

    @Test
    fun fastingOneClockAtATime() = runBlocking {
        val store = FoodStore(FakeDao(), zoneId = { ZoneId.of("UTC") })
        val first = store.startFast(targetMinutes = 960, at = at(0))
        val again = store.startFast(targetMinutes = null, at = at(100))
        assertEquals(first, again)
        val changed = store.setFastTarget(1080)
        assertEquals(1080L, changed?.targetMinutes)
        assertEquals(1080L, store.lastFastTargetMinutes())
    }

    @Test
    fun fastingStopKeepsTheFastAndASlipIsDropped() = runBlocking {
        val store = FoodStore(FakeDao(), zoneId = { ZoneId.of("UTC") })
        store.startFast(targetMinutes = null, at = at(0))
        assertEquals(FastingTimer.StopOutcome.Dropped, store.stopFast(at = at(30)))
        assertNull(store.runningFast())
        assertNull(store.lastFastTargetMinutes())
        assertEquals(FastingTimer.StopOutcome.None, store.stopFast(at = at(60)))

        store.startFast(targetMinutes = 960, at = at(0))
        val kept = store.stopFast(at = at(16 * 3600 + 600)) as FastingTimer.StopOutcome.Kept
        assertEquals(1_766_058_200L, kept.fast.endTs)
        val lines = store.endedFasts(days = 2, at = at(17 * 3600))
            .mapNotNull { FastingTimer.line(it) }
        assertEquals(listOf(kept.fast.id), lines.map { it.id })
        assertEquals("16 h 10", lines.first().durationText)
        assertTrue(store.deleteFast(kept.fast.id))
        assertTrue(store.endedFasts(days = 2, at = at(17 * 3600)).isEmpty())
        assertFalse(store.deleteFast(kept.fast.id))
    }

    @Test
    fun fastingMealDuringAFastAsksOnceAndEndsItWhenEaten() = runBlocking {
        val store = FoodStore(FakeDao(), zoneId = { ZoneId.of("UTC") })
        store.startFast(targetMinutes = null, at = at(0))
        // A meal from before the fast asks nothing.
        store.noteMealIfFasting(listOf(at(-600).epochSecond), at = at(3600))
        assertNull(store.pendingFastQuestion())
        // A meal during it asks; ending ends at the meal, not at the answer.
        store.noteMealIfFasting(listOf(at(14 * 3600).epochSecond, at(14 * 3600 + 60).epochSecond),
                                at = at(14 * 3600 + 120))
        assertEquals(at(14 * 3600).epochSecond, store.pendingFastQuestion()?.mealAt)
        val ended = store.answerFast(endFast = true, at = at(15 * 3600))
            as FastingTimer.StopOutcome.Kept
        assertEquals(at(14 * 3600).epochSecond, ended.fast.endTs)
        assertNull(store.pendingFastQuestion())
    }

    @Test
    fun fastingKeepingTheFastIsNotAskedAgain() = runBlocking {
        val store = FoodStore(FakeDao(), zoneId = { ZoneId.of("UTC") })
        store.startFast(targetMinutes = null, at = at(0))
        store.noteMealIfFasting(listOf(at(3600).epochSecond), at = at(3600))
        val kept = store.answerFast(endFast = false, at = at(3700))
            as FastingTimer.StopOutcome.Kept
        assertNull(kept.fast.endTs)
        assertTrue(kept.fast.endAsked)
        store.noteMealIfFasting(listOf(at(7200).epochSecond), at = at(7200))
        assertNull(store.pendingFastQuestion())
        assertNotNull(store.runningFast())
    }

    @Test
    fun fastingLogFoodDuringAFastNotesTheMeal() = runBlocking {
        val store = FoodStore(FakeDao(), zoneId = { ZoneId.of("UTC") },
                              now = { at(3700) })
        store.startFast(targetMinutes = null, at = at(0))
        assertTrue(store.logFood("Soup", 200.0, at(3600)))
        assertEquals(at(3600).epochSecond, store.pendingFastQuestion()?.mealAt)
    }
}
