package com.mova.analytics

import java.time.Instant
import java.time.ZoneId
import java.util.UUID

/**
 * Pure helpers over the food log — logical-day stamping, meal grouping, entry builders.
 * Database-free: every function takes its inputs.
 *
 * Swift twin: `Packages/StrandAnalytics/…/FoodLog.swift`.
 * noop_forge source: `Packages/StrandCore/…/Food/FoodLog.swift` — spec-A slice only (no catalogue,
 * pots, favourites or estimation).
 *
 * The analytics layer cannot see `com.mova.data` (the dependency runs the other way), so the
 * entry shape these functions read and build is [Entry] — the data layer maps `FoodEntry` rows
 * into it, the same seam `WeightSeries.ManualWeighIn` draws for weigh-ins.
 */
object FoodLog {

    /** The fields `meals`/`edited`/`quickEntry` need off a stored entry — mirrors the columns
     *  `FoodEntry` (Room) / `FoodEntry` (Swift row) carry.
     *  Swift analogue: `meals(_:)` taking `[FoodEntry]` directly. */
    data class Entry(
        val id: String,
        val deviceId: String,
        /** When it was eaten, epoch seconds. */
        val loggedAt: Long,
        /** The LOGICAL day of `loggedAt` (04:00 rollover), banked at write time. */
        val day: String,
        /** The wearer-picked meal token; null groups the entry by its time. */
        val meal: String?,
        val name: String,
        val kcal: Double,
        val proteinG: Double? = null,
        val carbsG: Double? = null,
        val fatG: Double? = null,
        val note: String? = null,
        val origin: String,
        val createdAt: Long,
        val updatedAt: Long,
    )

    // MARK: Meals

    /** The meal an entry counts to. Swift twin: `FoodLog.MealKind`. */
    enum class MealKind(val storageToken: String) {
        BREAKFAST("breakfast"), LUNCH("lunch"), DINNER("dinner"), SNACK("snack");

        companion object {
            /** The meal a time of day usually is, when the wearer did not pick one.
             *  Swift twin: `FoodLog.MealKind.around`. */
            fun around(at: Instant, zone: ZoneId = ZoneId.systemDefault()): MealKind {
                val clock = at.atZone(zone)
                val minutes = clock.hour * 60 + clock.minute
                return when (minutes) {
                    in 4 * 60 until 10 * 60 + 30 -> BREAKFAST
                    in 11 * 60 until 15 * 60 -> LUNCH
                    in 17 * 60 until 22 * 60 -> DINNER
                    else -> SNACK
                }
            }

            /** The kind a stored `meal` token names, or null for anything else (the entry then
             *  groups by its time, exactly as an unpicked meal does). */
            fun of(token: String?): MealKind? =
                entries.firstOrNull { it.storageToken == token }
        }
    }

    /** The summed nutrients of a meal or a day: `kcal` is always known (every entry carries it);
     *  the macros stay null when NO contributing entry knew them — unknown is not zero.
     *  Swift twin: `FoodLog.FoodTotals`. */
    data class FoodTotals(
        val kcal: Double = 0.0,
        val proteinG: Double? = null,
        val carbsG: Double? = null,
        val fatG: Double? = null,
    ) {
        /** `this + other`, each macro summing only when at least one side knew it.
         *  Swift twin: `FoodLog.FoodTotals.+`. */
        operator fun plus(other: FoodTotals) = FoodTotals(
            kcal = kcal + other.kcal,
            proteinG = proteinG?.let { it + (other.proteinG ?: 0.0) } ?: other.proteinG,
            carbsG = carbsG?.let { it + (other.carbsG ?: 0.0) } ?: other.carbsG,
            fatG = fatG?.let { it + (other.fatG ?: 0.0) } ?: other.fatG,
        )

        companion object {
            /** The total of `entries` — the same fold the store's day re-bank applies.
             *  Swift twin: `FoodLog.FoodTotals.sum`. */
            fun sum(entries: List<Entry>): FoodTotals =
                entries.fold(FoodTotals()) { acc, e ->
                    acc + FoodTotals(e.kcal, e.proteinG, e.carbsG, e.fatG)
                }
        }
    }

    /** Entries eaten together: within [MEAL_GAP] of the previous one, or sharing a meal
     *  the wearer picked. Swift twin: `FoodLog.Meal`. */
    data class Meal(
        val kind: MealKind,
        val start: Instant,
        val entries: List<Entry>,
        val totals: FoodTotals,
    ) {
        /** The first entry's id — the stable row a list can key on. */
        val id: String get() = entries.firstOrNull()?.id ?: ""
    }

    /** One logical day of the log — its entries, its meal groups and their summed totals.
     *  Swift twin: `FoodLog.FoodDay`. */
    data class FoodDay(
        val day: String,
        val entries: List<Entry>,
        val meals: List<Meal>,
        val totals: FoodTotals,
    )

    /** How far apart two entries can be and still be one meal.
     *  Swift twin: `FoodLog.mealGap` (45 * 60 seconds). */
    const val MEAL_GAP: Long = 45 * 60

    /** The day's entries as meals, in eating order: an entry joins the meal before it when it
     *  names the SAME picked meal, or when neither entry picked one and they are no more than
     *  [MEAL_GAP] apart. Everything else starts a meal; an unpicked entry's kind comes
     *  from `MealKind.around`.
     *  Swift twin: `FoodLog.meals`. */
    fun meals(entries: List<Entry>, zone: ZoneId = ZoneId.systemDefault()): List<Meal> {
        val meals = mutableListOf<Meal>()
        for (entry in entries.sortedWith(compareBy({ it.loggedAt }, { it.createdAt }, { it.id }))) {
            val at = Instant.ofEpochSecond(entry.loggedAt)
            val kind = MealKind.of(entry.meal) ?: MealKind.around(at, zone)
            val last = meals.lastOrNull()
            val previous = last?.entries?.lastOrNull()
            if (last != null && previous != null &&
                ((entry.meal != null && entry.meal == previous.meal) ||
                    (entry.meal == null && previous.meal == null &&
                        entry.loggedAt - previous.loggedAt <= MEAL_GAP))
            ) {
                val totals = last.totals +
                    FoodTotals(entry.kcal, entry.proteinG, entry.carbsG, entry.fatG)
                meals[meals.lastIndex] =
                    Meal(last.kind, last.start, last.entries + entry, totals)
            } else {
                meals.add(Meal(kind, at, listOf(entry),
                               FoodTotals(entry.kcal, entry.proteinG, entry.carbsG, entry.fatG)))
            }
        }
        return meals
    }

    // MARK: Entries

    /** The day an entry logged at [at] counts to — the LOGICAL day (04:00 rollover).
     *  Swift twin: `FoodLog.day`. */
    fun day(of: Instant, zone: ZoneId = ZoneId.systemDefault()): String =
        LogicalDay.key(of, zone = zone)

    /** A calorie figure without a food ("about 600 kcal at the canteen") — the spec-A entry
     *  builder. `note` is MOVA's free-text field (the fork keeps none).
     *  Swift twin: `FoodLog.quickEntry`. */
    fun quickEntry(name: String, kcal: Double, proteinG: Double? = null, carbsG: Double? = null,
                   fatG: Double? = null, at: Instant, meal: MealKind? = null,
                   note: String? = null, deviceId: String,
                   id: String = UUID.randomUUID().toString(),
                   now: Instant = Instant.now(),
                   zone: ZoneId = ZoneId.systemDefault()): Entry {
        val stamp = now.epochSecond
        return Entry(id = id, deviceId = deviceId, loggedAt = at.epochSecond,
                     day = day(of = at, zone = zone),
                     meal = meal?.storageToken, name = name, kcal = kcal, proteinG = proteinG,
                     carbsG = carbsG, fatG = fatG, note = note, origin = "quick",
                     createdAt = stamp, updatedAt = stamp)
    }

    /** The same entry with another name, amount, time, meal, macros or note. `at` re-stamps the
     *  logical day; the [FieldEdit] sentinels keep "leave it" apart from "clear it" (Swift's
     *  `Double??` / `MealKind??` / `String??` shape — Kotlin has no double-optional).
     *  Swift twin: `FoodLog.edited`. */
    fun edited(entry: Entry, name: String? = null, kcal: Double? = null,
               proteinG: FieldEdit<Double> = FieldEdit.Keep,
               carbsG: FieldEdit<Double> = FieldEdit.Keep,
               fatG: FieldEdit<Double> = FieldEdit.Keep, at: Instant? = null,
               meal: FieldEdit<MealKind> = FieldEdit.Keep,
               note: FieldEdit<String> = FieldEdit.Keep,
               now: Instant = Instant.now(),
               zone: ZoneId = ZoneId.systemDefault()): Entry = entry.copy(
        name = name ?: entry.name,
        kcal = kcal ?: entry.kcal,
        proteinG = if (proteinG is FieldEdit.Write) proteinG.value else entry.proteinG,
        carbsG = if (carbsG is FieldEdit.Write) carbsG.value else entry.carbsG,
        fatG = if (fatG is FieldEdit.Write) fatG.value else entry.fatG,
        loggedAt = at?.epochSecond ?: entry.loggedAt,
        day = at?.let { day(of = it, zone = zone) } ?: entry.day,
        meal = if (meal is FieldEdit.Write) meal.value?.storageToken else entry.meal,
        note = if (note is FieldEdit.Write) note.value else entry.note,
        updatedAt = now.epochSecond,
    )
}

/** Marker for `edited`'s "clear it" vs "leave it" — `Write(x)` writes x (a null clears),
 *  `Keep` keeps the stored value. Swift analogue: the `T??` double-optional parameter. */
sealed interface FieldEdit<out T> {
    object Keep : FieldEdit<Nothing>
    data class Write<T>(val value: T?) : FieldEdit<T>
}
