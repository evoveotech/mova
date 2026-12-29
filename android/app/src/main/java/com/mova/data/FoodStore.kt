package com.mova.data

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import androidx.room.Transaction
import androidx.room.Upsert
import com.mova.analytics.FastingTimer
import com.mova.analytics.FieldEdit
import com.mova.analytics.FoodLog
import java.time.Instant
import java.time.ZoneId
import java.util.UUID

/** Room half of `foodEntry` — twin of GRDB `FoodStore.swift` (v54 / Room 47, spec 032 / F5-A).
 *
 *  The book is `foodEntry` (one row per thing the wearer ate); the daily `metricSeries`
 *  projection under [FOOD_LOG_SOURCE_ID] is HOW the rest of the app sees the day totals — every
 *  write re-banks the touched day(s) in the same transaction so the two can never drift.
 *  `day` is the LOGICAL day of `loggedAt` (04:00 rollover, `LogicalDay.key`), banked at write
 *  time; never re-keyed, so each entry counts once, on one day. */
@Dao
interface FoodDao {

    /** Raw upsert of entries: REPLACE on the `id` PK or the natural index — re-logging the same
     *  (deviceId, loggedAt, name, kcal) dedups instead of duplicating, mirroring the Swift
     *  `INSERT OR REPLACE`. It backs the inner write of `WhoopStore.saveFoodEntries`, which owns
     *  the pair claim — prefer [saveFoodEntries] (which also re-banks). */
    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertFoodEntriesRaw(rows: List<FoodEntry>)

    /** Entries on days in [from, to] (lexicographic yyyy-MM-dd compare), in eating order.
     *  Swift twin: `WhoopStore.foodEntries(deviceId:from:to:)`. */
    @Query("SELECT * FROM foodEntry WHERE deviceId = :deviceId AND day >= :from AND day <= :to " +
           "ORDER BY loggedAt, createdAt, id")
    suspend fun foodEntries(deviceId: String, from: String, to: String): List<FoodEntry>

    /** One entry by id. Swift twin: `WhoopStore.foodEntry(id:)`. */
    @Query("SELECT * FROM foodEntry WHERE id = :id")
    suspend fun foodEntry(id: String): FoodEntry?

    /** Entries by ids, in eating order — backs delete/owner checks. */
    @Query("SELECT * FROM foodEntry WHERE id IN (:ids) ORDER BY loggedAt, createdAt, id")
    suspend fun foodEntriesByIds(ids: List<String>): List<FoodEntry>

    /** The days the given ids currently count to — an edit can move an entry's day, so the day
     *  it moved AWAY from needs its totals re-banked too (the Swift `SELECT day … WHERE id IN`
     *  union). */
    @Query("SELECT day FROM foodEntry WHERE id IN (:ids)")
    suspend fun daysOfFoodEntries(ids: List<String>): List<String>

    /** Every entry of one day, for the re-bank. */
    @Query("SELECT * FROM foodEntry WHERE day = :day ORDER BY loggedAt, createdAt, id")
    suspend fun foodEntriesForDay(day: String): List<FoodEntry>

    @Query("DELETE FROM foodEntry WHERE id IN (:ids)")
    suspend fun deleteFoodEntriesRaw(ids: List<String>)

    /** metricSeries projection primitives — same table WhoopDao reads/writes. */
    @Upsert
    suspend fun upsertMetricSeries(rows: List<MetricSeriesRow>)

    /** Drop the day's banked keys under [FOOD_LOG_SOURCE_ID] — the re-bank's first half. */
    @Query("DELETE FROM metricSeries WHERE deviceId = :sourceId AND day = :day AND `key` IN (:keys)")
    suspend fun deleteMetricSeriesForKeys(sourceId: String, day: String, keys: List<String>)

    /**
     * Stores entries (new or edited) and re-banks the totals of every day they touch — the days
     * they moved away from included — in one transaction. Returns false and writes nothing when
     * an entry is not a real meal: a blank name, a non-finite or absurd kcal, a bad macro, or a
     * malformed day key.
     * Swift twin: `WhoopStore.saveFoodEntries`.
     */
    @Transaction
    suspend fun saveFoodEntries(entries: List<FoodEntry>): Boolean {
        if (entries.isEmpty() || entries.any { !isValidFoodEntry(it) }) return false
        // Collect the days BEFORE the write: an edit keeps the row's id but may move its day,
        // and the day it moved AWAY from needs its totals re-banked too.
        val days = entries.map { it.day }.toMutableSet()
        days.addAll(daysOfFoodEntries(entries.map { it.id }))
        insertFoodEntriesRaw(entries)
        for (day in days) rebankFoodDay(day)
        return true
    }

    /**
     * Removes entries and re-banks their days in one transaction. Returns the removed entries,
     * so the caller can act on what was deleted.
     * Swift twin: `WhoopStore.deleteFoodEntries`.
     */
    @Transaction
    suspend fun deleteFoodEntries(ids: List<String>): List<FoodEntry> {
        if (ids.isEmpty()) return emptyList()
        val removed = foodEntriesByIds(ids)
        deleteFoodEntriesRaw(ids)
        for (day in removed.map { it.day }.toSet()) rebankFoodDay(day)
        return removed
    }

    /**
     * Sums every entry of a day into the banked totals; an empty day loses its rows. Calories
     * always bank for a logged day (a logged day of only water is a real zero); the macros only
     * when some entry knew them, so an unknown stays unknown.
     * Swift twin: `WhoopStore.rebankFoodDay`.
     */
    @Transaction
    suspend fun rebankFoodDay(day: String) {
        deleteMetricSeriesForKeys(FOOD_LOG_SOURCE_ID, day, FOOD_LOG_DAY_KEYS.map { it.second })
        val entries = foodEntriesForDay(day)
        if (entries.isEmpty()) return
        val rows = mutableListOf(
            MetricSeriesRow(FOOD_LOG_SOURCE_ID, day, FOOD_LOG_DAY_KEYS[0].second,
                            entries.sumOf { it.kcal })
        )
        val protein = entries.mapNotNull { it.proteinG }
        if (protein.isNotEmpty())
            rows.add(MetricSeriesRow(FOOD_LOG_SOURCE_ID, day, FOOD_LOG_DAY_KEYS[1].second, protein.sum()))
        val carbs = entries.mapNotNull { it.carbsG }
        if (carbs.isNotEmpty())
            rows.add(MetricSeriesRow(FOOD_LOG_SOURCE_ID, day, FOOD_LOG_DAY_KEYS[2].second, carbs.sum()))
        val fat = entries.mapNotNull { it.fatG }
        if (fat.isNotEmpty())
            rows.add(MetricSeriesRow(FOOD_LOG_SOURCE_ID, day, FOOD_LOG_DAY_KEYS[3].second, fat.sum()))
        upsertMetricSeries(rows)
    }

    // MARK: - Fasting windows (v54 table; the timer ops are spec 033 / F5-B)

    /** The wearer's fast that runs now, if any: the latest one without an end.
     *  Swift twin: `WhoopStore.runningFast`. */
    @Query("SELECT * FROM fastingWindow WHERE deviceId = :deviceId AND endTs IS NULL " +
           "ORDER BY startTs DESC LIMIT 1")
    suspend fun runningFast(deviceId: String): FastingWindow?

    /** The wearer's fasts that ended from [from] through [to] (unix seconds), newest first. A
     *  running fast is not among them. Swift twin: `WhoopStore.endedFasts`. */
    @Query("SELECT * FROM fastingWindow WHERE deviceId = :deviceId AND endTs IS NOT NULL " +
           "AND endTs >= :from AND endTs <= :to ORDER BY endTs DESC")
    suspend fun endedFasts(deviceId: String, from: Long, to: Long): List<FastingWindow>

    /** The wearer's fast most recently started, running or ended: what the next fast offers
     *  as its length. Swift twin: `WhoopStore.latestFast`. */
    @Query("SELECT * FROM fastingWindow WHERE deviceId = :deviceId ORDER BY startTs DESC LIMIT 1")
    suspend fun latestFast(deviceId: String): FastingWindow?

    /** Writes [window], replacing the row with the same id.
     *  Swift twin: `WhoopStore.saveFastingWindow`. */
    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun saveFastingWindow(window: FastingWindow)

    /** Removes the fast with [id]; returns the rows removed (0 or 1).
     *  Swift twin: `WhoopStore.deleteFastingWindow`. */
    @Query("DELETE FROM fastingWindow WHERE id = :id")
    suspend fun deleteFastingWindow(id: String): Int

    companion object {
        /** The constant device-id MOVA's own food entries are written under (the `mova-weight`
         *  idiom). Swift twin: `WhoopStore.foodDeviceId`. */
        const val FOOD_DEVICE_ID = "mova-food"

        /** The constant device-id MOVA's own fasting windows are written under — the wearer's
         *  fasts are one device-independent stream, like the log itself.
         *  Swift twin: `WhoopStore.fastingDeviceId`. */
        const val FASTING_DEVICE_ID = "mova-fasting"

        /** The constant device-id the daily food totals are banked under in `metricSeries`.
         *  Swift twin: `WhoopStore.foodLogSourceId`. */
        const val FOOD_LOG_SOURCE_ID = "food-log"

        /** The entry columns -> the metricSeries day keys they bank into: kcal always banks; the
         *  macros only when some entry knew them. Swift twin: `WhoopStore.foodLogDayKeys`. */
        val FOOD_LOG_DAY_KEYS: List<Pair<String, String>> = listOf(
            "kcal" to "calories_in", "proteinG" to "protein_g",
            "carbsG" to "carbs_g", "fatG" to "fat_g",
        )

        /** Whether an entry is real enough to store: a non-blank name, a finite kcal inside the
         *  plausible bound, finite non-negative macros when present, and a day key of the right
         *  shape. Swift twin: `WhoopStore.isValidFoodEntry`. */
        fun isValidFoodEntry(entry: FoodEntry): Boolean {
            val macros = listOfNotNull(entry.proteinG, entry.carbsG, entry.fatG)
            return entry.name.isNotBlank() &&
                entry.kcal.isFinite() && entry.kcal >= 0 && entry.kcal < 50_000 &&
                entry.day.length == 10 &&
                macros.all { it.isFinite() && it >= 0 && it < 1_000_000 }
        }
    }
}

/** The entity row -> the pure [FoodLog.Entry] the analytics layer reads. */
internal fun FoodEntry.asLogEntry(): FoodLog.Entry = FoodLog.Entry(
    id = id, deviceId = deviceId, loggedAt = loggedAt, day = day, meal = meal, name = name,
    kcal = kcal, proteinG = proteinG, carbsG = carbsG, fatG = fatG, note = note,
    origin = origin, createdAt = createdAt, updatedAt = updatedAt,
)

/** The pure [FoodLog.Entry] -> the entity row the DAO writes. */
internal fun FoodLog.Entry.asFoodEntry(): FoodEntry = FoodEntry(
    id = id, deviceId = deviceId, loggedAt = loggedAt, day = day, meal = meal, name = name,
    kcal = kcal, proteinG = proteinG, carbsG = carbsG, fatG = fatG, note = note,
    origin = origin, createdAt = createdAt, updatedAt = updatedAt,
)

/** The entity row -> the pure [FastingTimer.Fast] the analytics layer reads. */
internal fun FastingWindow.asFast(): FastingTimer.Fast = FastingTimer.Fast(
    id = id, deviceId = deviceId, startTs = startTs, endTs = endTs,
    targetMinutes = targetMinutes?.toLong(), mealAt = mealAt, endAsked = endAsked,
    createdTs = createdTs,
)

/** The pure [FastingTimer.Fast] -> the entity row the DAO writes. */
internal fun FastingTimer.Fast.asWindow(): FastingWindow = FastingWindow(
    id = id, deviceId = deviceId, startTs = startTs, endTs = endTs,
    targetMinutes = targetMinutes?.toInt(), mealAt = mealAt, endAsked = endAsked,
    createdTs = createdTs,
)

/**
 * Wearer operations over `foodEntry` + its `food-log` projection — every write keeps the table
 * and the banked day totals in lockstep through the DAO. Kotlin analogue of the Swift
 * `Repository` food facade (`RepositoryFood.swift`, spec 032) — same split as
 * `BodyWeightStore` / `ScheduledSessionStore`.
 */
internal class FoodStore(
    private val dao: FoodDao,
    private val zoneId: () -> ZoneId = { ZoneId.systemDefault() },
    private val now: () -> Instant = { Instant.now() },
) {
    constructor(db: WhoopDatabase) : this(db.foodDao())

    /** One logical day of the log: its entries, its meal groups, and the summed totals —
     *  re-derived from the rows (the banked `metricSeries` copy must say the same).
     *  Swift twin: `Repository.foodDay`. */
    suspend fun foodDay(day: String): FoodLog.FoodDay {
        val entries = foodEntries(day, day)
        return FoodLog.FoodDay(day = day, entries = entries, meals = FoodLog.meals(entries, zoneId()),
                               totals = FoodLog.FoodTotals.sum(entries))
    }

    /** Entries on days in [from, to] in eating order. Swift twin: `Repository.foodEntries`. */
    suspend fun foodEntries(from: String, to: String): List<FoodLog.Entry> =
        dao.foodEntries(FoodDao.FOOD_DEVICE_ID, from, to).map { it.asLogEntry() }

    /**
     * Log "about [kcal] kcal of [name] at [at]" — the spec-A quick entry. Returns false when the
     * entry fails validation (blank name, absurd kcal).
     * Swift twin: `Repository.logFood`.
     */
    suspend fun logFood(name: String, kcal: Double, at: Instant, meal: FoodLog.MealKind? = null,
                        proteinG: Double? = null, carbsG: Double? = null, fatG: Double? = null,
                        note: String? = null): Boolean {
        val entry = FoodLog.quickEntry(name = name, kcal = kcal, proteinG = proteinG,
                                       carbsG = carbsG, fatG = fatG, at = at, meal = meal,
                                       note = note, deviceId = FoodDao.FOOD_DEVICE_ID,
                                       now = now())
        return dao.saveFoodEntries(listOf(entry.asFoodEntry())).also { saved ->
            // A meal eaten during a running fast: the next screen asks once whether it ended
            // the fast (the fork's `FoodLog.save` hook).
            if (saved) noteMealIfFasting(listOf(entry.loggedAt))
        }
    }

    /** Apply an edit through `FoodLog.edited` and store the result — day moves re-bank both days.
     *  Only a MOVA-owned entry may be edited; returns false for an unknown or foreign id.
     *  Swift twin: `Repository.updateFood`. */
    suspend fun updateFood(id: String, name: String? = null, kcal: Double? = null,
                           proteinG: FieldEdit<Double> = FieldEdit.Keep,
                           carbsG: FieldEdit<Double> = FieldEdit.Keep,
                           fatG: FieldEdit<Double> = FieldEdit.Keep, at: Instant? = null,
                           meal: FieldEdit<FoodLog.MealKind> = FieldEdit.Keep,
                           note: FieldEdit<String> = FieldEdit.Keep): Boolean {
        val stored = dao.foodEntry(id) ?: return false
        if (stored.deviceId != FoodDao.FOOD_DEVICE_ID) return false
        val next = FoodLog.edited(stored.asLogEntry(), name = name, kcal = kcal,
                                  proteinG = proteinG, carbsG = carbsG, fatG = fatG, at = at,
                                  meal = meal, note = note, now = now())
        return dao.saveFoodEntries(listOf(next.asFoodEntry())).also { saved ->
            if (saved) noteMealIfFasting(listOf(next.loggedAt))
        }
    }

    /** Delete the entry — the day's banked totals follow in the same transaction. Only a
     *  MOVA-owned row may be deleted; returns false otherwise.
     *  Swift twin: `Repository.deleteFood`. */
    suspend fun deleteFood(id: String): Boolean {
        val stored = dao.foodEntry(id) ?: return false
        if (stored.deviceId != FoodDao.FOOD_DEVICE_ID) return false
        return dao.deleteFoodEntries(listOf(id)).isNotEmpty()
    }

    // MARK: - Fasting timer (spec 033 / F5-B)

    /** The fast that runs now, if any. Swift twin: `Repository.runningFast`. */
    suspend fun runningFast(): FastingTimer.Fast? =
        dao.runningFast(FoodDao.FASTING_DEVICE_ID)?.asFast()

    /** The length the next fast offers: the one chosen for the fast before, or none.
     *  Swift twin: `FastingTimer.lastTargetMinutes`. */
    suspend fun lastFastTargetMinutes(): Long? =
        dao.latestFast(FoodDao.FASTING_DEVICE_ID)?.targetMinutes?.toLong()

    /** Starts a fast at [at] aiming for [targetMinutes] (null: no length). A fast that already
     *  runs is returned as it is: there is one clock, never two.
     *  Swift twin: `FastingTimer.start`. */
    suspend fun startFast(targetMinutes: Long?, at: Instant = now()): FastingTimer.Fast {
        dao.runningFast(FoodDao.FASTING_DEVICE_ID)?.let { return it.asFast() }
        val fast = FastingTimer.newFast(id = UUID.randomUUID().toString(),
                                        deviceId = FoodDao.FASTING_DEVICE_ID,
                                        now = at.epochSecond, targetMinutes = targetMinutes)
        dao.saveFastingWindow(fast.asWindow())
        return fast
    }

    /** Changes the length of the running fast. Null when no fast runs.
     *  Swift twin: `FastingTimer.setTarget`. */
    suspend fun setFastTarget(minutes: Long?): FastingTimer.Fast? {
        val running = dao.runningFast(FoodDao.FASTING_DEVICE_ID) ?: return null
        val next = running.copy(targetMinutes = minutes?.takeIf { it > 0 }?.toInt())
        dao.saveFastingWindow(next)
        return next.asFast()
    }

    /** Ends the running fast at [at]. [FastingTimer.StopOutcome.Kept] saves the end;
     *  [FastingTimer.StopOutcome.Dropped] (a stop within `MINIMUM_SECONDS` of the start)
     *  removes the row; [FastingTimer.StopOutcome.None] means no fast ran.
     *  Swift twin: `FastingTimer.stop`. */
    suspend fun stopFast(at: Instant = now()): FastingTimer.StopOutcome {
        val running = dao.runningFast(FoodDao.FASTING_DEVICE_ID)
            ?: return FastingTimer.StopOutcome.None
        return when (val outcome = FastingTimer.stopping(running.asFast(), at.epochSecond)) {
            is FastingTimer.StopOutcome.Dropped -> {
                dao.deleteFastingWindow(running.id)
                FastingTimer.StopOutcome.Dropped
            }
            is FastingTimer.StopOutcome.Kept -> {
                dao.saveFastingWindow(outcome.fast.asWindow())
                outcome
            }
            is FastingTimer.StopOutcome.None -> outcome
        }
    }

    /** Called after meals were saved: the first one eaten during a running fast whose question
     *  was not asked yet is kept, so the next screen asks once whether it ended the fast.
     *  Swift twin: `FastingTimer.noteMeal`. */
    suspend fun noteMealIfFasting(loggedAt: List<Long>, at: Instant = now()) {
        val running = dao.runningFast(FoodDao.FASTING_DEVICE_ID) ?: return
        FastingTimer.notingMeal(running.asFast(), loggedAt, at.epochSecond)?.let {
            dao.saveFastingWindow(it.asWindow())
        }
    }

    /** The running fast whose meal question waits to be asked, if any.
     *  Swift twin: `FastingTimer.pendingQuestion`. */
    suspend fun pendingFastQuestion(): FastingTimer.Fast? =
        dao.runningFast(FoodDao.FASTING_DEVICE_ID)?.asFast()?.takeIf { FastingTimer.asksToEnd(it) }

    /** The wearer's answer: `endFast` ends the fast when the meal was eaten; either way the
     *  fast is not asked again. Swift twin: `FastingTimer.answer`. */
    suspend fun answerFast(endFast: Boolean, at: Instant = now()): FastingTimer.StopOutcome {
        val running = dao.runningFast(FoodDao.FASTING_DEVICE_ID)
            ?: return FastingTimer.StopOutcome.None
        val answered = FastingTimer.answering(running.asFast(), endFast, at.epochSecond)
        dao.saveFastingWindow(answered.updated.asWindow())
        val stopAt = answered.stopAt ?: return FastingTimer.StopOutcome.Kept(answered.updated)
        return stopFast(Instant.ofEpochSecond(stopAt))
    }

    /** Fasts that ended in the last [days] days up to [at], newest first.
     *  Swift twin: `FastingTimer.ended`. */
    suspend fun endedFasts(days: Int, at: Instant = now()): List<FastingTimer.Fast> {
        val (from, to) = FastingTimer.endedRange(at.epochSecond, days)
        return dao.endedFasts(FoodDao.FASTING_DEVICE_ID, from, to).map { it.asFast() }
    }

    /** Removes a fast. True when a row went. Swift twin: `FastingTimer.delete`. */
    suspend fun deleteFast(id: String): Boolean = dao.deleteFastingWindow(id) > 0
}
