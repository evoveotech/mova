package com.mova.analytics

import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId

/**
 * THE one place body weight is resolved from its sources.
 *
 * Swift twin: `Packages/StrandAnalytics/…/WeightSeries.swift` (pure half; the store-reading
 * helpers live on the repository layer there too).
 * noop_forge source: `Packages/StrandCore/…/WeightSeries.swift`.
 *
 * Weight arrives from two places that will never be merged into one store:
 *
 *  - `health-connect` / `apple-health` — daily `metricSeries` cells, latest-of-day, imported from
 *    the phone's health store. Mutable at the source: a sample can be corrected or deleted in the
 *    store long after it synced.
 *  - `mova-weight` — the daily projection of `bodyWeightEntry` (Room 46 / GRDB v53), the weigh-ins
 *    the user typed into MOVA, which are editable and deletable here and carry a precise instant.
 *
 * Health readings are deliberately NOT copied into `bodyWeightEntry`. A copy would need permanent
 * reconciliation against a source that changes behind it. Instead the two are UNIONED per day —
 * the same "one source wins a day, never a sum" model the resolver applies to every other metric.
 */
object WeightSeries {

    /** Where a resolved weight value came from. Display-facing: the detail list labels each row
     *  with it. [APPLE_HEALTH] is the IMPORTED tier — on Android the same slot carries Health
     *  Connect days and the surface labels it accordingly; a phone has one health store or the
     *  other, never both.
     *  Swift twin: `WeightSource`. */
    enum class WeightSource(val storageToken: String) {
        /** Typed into MOVA (editable here). */
        MANUAL("manual"),

        /** Imported from the phone's health store (read-only here — edit it there). */
        APPLE_HEALTH("appleHealth"),
    }

    /** One resolved day of the weight series.
     *  Swift twin: `WeightPoint`. */
    data class WeightPoint(val day: String, val value: Double, val source: WeightSource)

    /** The fields `mergeEntries` needs off a stored weigh-in — the analytics layer cannot see
     *  `com.mova.data.BodyWeightEntry` (the dependency runs the other way), so the repository
     *  maps rows into this shape. Mirrors the fields `BodyWeightRow` carries.
     *  Swift analogue: `mergeEntries(manual:)` taking `[BodyWeightRow]` directly. */
    data class ManualWeighIn(
        val id: String,
        val day: String,
        val weightKg: Double,
        /** Precise instant, epoch seconds. */
        val takenAt: Instant,
        val note: String?,
        /** A `BodyWeightRow.WaterMark` raw token; kept as a string (a future mark needs no
         *  migration). Null when the weigh-in carries no mark. */
        val waterMark: String?,
    )

    /** One row in the weigh-in history list. A [WeightSource.MANUAL] entry carries the id and
     *  instant needed to edit or delete it; an imported day carries neither, because MOVA does
     *  not own it.
     *  Swift twin: `WeightEntry`. */
    data class WeightEntry(
        /** Stable row identity: the entry id for a MOVA weigh-in, the day key for an imported day. */
        val id: String,
        val day: String,
        val value: Double,
        val source: WeightSource,
        /** Precise instant, when the source records one. The imported daily cell does not. */
        val takenAt: Instant?,
        val note: String?,
        /** A `BodyWeightRow.WaterMark` raw token; null for an imported day. */
        val waterMark: String?,
    ) {
        /** Whether this row can be edited or deleted in MOVA. False for imported days: the
         *  measurement lives in the health store, and pretending to delete it here would delete
         *  nothing.
         *  Swift twin: `WeightEntry.isEditable`. */
        val isEditable: Boolean get() = source == WeightSource.MANUAL
    }

    /** One per-day series point as a day/value pair — the shape `Repository.series` returns. */
    data class DayValue(val day: String, val value: Double)

    /** A `yyyy-MM-dd` day key as an epoch-SECONDS Instant, anchored at NOON in [zone] so a
     *  timezone shift can never move a weigh-in onto the neighbouring day.
     *  Swift twin: `WeightSeries.date(forDay:in:)`. */
    fun dateForDay(day: String, zone: ZoneId): Instant? =
        runCatching { LocalDate.parse(day).atTime(LocalTime.NOON).atZone(zone).toInstant() }
            .getOrNull()

    /** Union two per-day series into one, MOVA's own weigh-in winning any day both cover.
     *
     *  Manual wins because a person typed it: if someone corrects a scale reading in MOVA for a
     *  day Health also has, the correction is the newer intent. It is a per-day choice, never a
     *  sum — two sources describing one body on one day are the same quantity measured twice.
     *
     *  The [imported] parameter carries the phone-store tier: `health-connect` points on Android,
     *  `apple-health` points on iOS (the facade concatenates both reads). Both inputs may be in
     *  any order; the result is oldest day first.
     *  Swift twin: `WeightSeries.merge`. */
    fun merge(manual: List<DayValue>, imported: List<DayValue>): List<WeightPoint> {
        val byDay = LinkedHashMap<String, WeightPoint>()
        // Imported first, so a manual entry on the same day overwrites it rather than the reverse.
        for (p in imported) byDay[p.day] = WeightPoint(p.day, p.value, WeightSource.APPLE_HEALTH)
        for (p in manual) byDay[p.day] = WeightPoint(p.day, p.value, WeightSource.MANUAL)
        return byDay.values.sortedBy { it.day }
    }

    /** Merge into the history LIST, which is finer-grained than the daily series: every MOVA
     *  weigh-in is its own row (several on one day are all shown, each with its instant), while
     *  the imported tier contributes one row per day it covers and none for a day MOVA already
     *  has a weigh-in on — otherwise the same morning appears twice, once uneditable.
     *
     *  Newest first: a history list is read from the top.
     *  Swift twin: `WeightSeries.mergeEntries`. */
    fun mergeEntries(manual: List<ManualWeighIn>, imported: List<DayValue>): List<WeightEntry> {
        val daysWithManual = manual.map { it.day }.toSet()
        val out = mutableListOf<WeightEntry>()
        for (row in manual) {
            out += WeightEntry(
                id = row.id, day = row.day, value = row.weightKg, source = WeightSource.MANUAL,
                takenAt = row.takenAt, note = row.note, waterMark = row.waterMark,
            )
        }
        for (p in imported) {
            if (daysWithManual.contains(p.day)) continue
            out += WeightEntry(
                id = "imported-${p.day}", day = p.day, value = p.value,
                source = WeightSource.APPLE_HEALTH, takenAt = null, note = null, waterMark = null,
            )
        }
        // Instant first where both have one, day key otherwise — an imported day sorts against a
        // MOVA weigh-in by day alone, which is all the resolution the daily cell actually carries.
        return out.sortedWith { a, b ->
            if (a.day != b.day) b.day.compareTo(a.day)
            else if (a.takenAt != null && b.takenAt != null) b.takenAt.compareTo(a.takenAt)
            else if (a.takenAt != null) -1   // a precise weigh-in sorts above the day's import
            else if (b.takenAt != null) 1
            else b.id.compareTo(a.id)
        }
    }

    /** Which of the three tiers a displayed body weight actually came from.
     *  Swift twin: `WeightDisplayTier`. */
    enum class WeightDisplayTier {
        /** The smoothed trend — what the weight goal is judged on. Only when the fold has settled. */
        TREND,

        /** The newest real measurement, because the trend is still cold-starting. */
        MEASURED,

        /** The profile `weightKg`: self-reported, never measured. The honest bottom tier. */
        PROFILE,
    }

    /** The weight a Today tile should show: [kg] plus the [tier] it came from. */
    data class DisplayWeight(val kg: Double, val tier: WeightDisplayTier)

    /** The weight a Today tile should show, and what it is.
     *
     *  The trend wins when it has settled — it is the number the goal card measures against. But
     *  a trend folded from two weigh-ins is not a trend, so an unsettled one falls back to the
     *  last real measurement rather than dressing up a cold start. The `> 10 kg` floor rejects a
     *  stray 0/garbage sample, not a real reading.
     *  Swift twin: `WeightSeries.displayWeight`. */
    fun displayWeight(summary: WeightTrendSummary?, profileWeightKg: Double): DisplayWeight {
        if (summary != null) {
            if (summary.isTrendReliable && summary.trendKg > 10) {
                return DisplayWeight(summary.trendKg, WeightDisplayTier.TREND)
            }
            if (summary.latestKg > 10) return DisplayWeight(summary.latestKg, WeightDisplayTier.MEASURED)
        }
        return DisplayWeight(profileWeightKg, WeightDisplayTier.PROFILE)
    }

}
