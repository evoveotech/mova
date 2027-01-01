package com.mova.analytics

import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZonedDateTime
import org.json.JSONArray

// MARK: - Spec 044 FR-04: the medication reminder planner
//
// Kotlin twin of `Packages/StrandAnalytics/.../MedicationSchedule.swift` — the pure day/time
// math behind medication reminders. It answers ONE question: "which unix-second instants does
// this plan fire at?", so the Android `AlarmManager` set and the iOS
// `UNCalendarNotificationTrigger` set land on the same wall-clock instants.
//
// All math is LOCAL wall-clock: "08:00" means 08:00 in the device's timezone whatever the
// offset — across a DST boundary the same "08:00" produces a different unix second, which is
// exactly what the oracle's DST-adjacent fixture pins. Weekday numbers are ISO 8601
// (1=Monday…7=Sunday); `java.time.DayOfWeek.value` IS the ISO number, so no conversion is
// needed on this side — the Swift twin converts Foundation's 1=Sunday through `isoWeekday`.
//
// Parity contract: byte-identical output with the Swift twin for every input; pinned by
// `Tools/MedScheduleOracle` (Swift generates, `MedicationScheduleTest` asserts verbatim).

object MedicationSchedule {

    /** One validated "HH:MM" plan time, kept as (hour, minute) so ordering is numeric. */
    data class PlanTime(val hour: Int, val minute: Int) : Comparable<PlanTime> {
        override fun compareTo(other: PlanTime): Int =
            if (hour != other.hour) hour - other.hour else minute - other.minute
    }

    /** Parse a stored `timesJson` payload into validated, sorted, de-duplicated times.
     *  Malformed JSON or non-"HH:MM" entries drop out individually; a payload that yields no
     *  valid time returns []. Mirrors the Swift `parseTimes` byte-for-byte. */
    fun parseTimes(timesJson: String): List<PlanTime> {
        val arr = runCatching { JSONArray(timesJson) }.getOrNull() ?: return emptyList()
        val out = mutableListOf<PlanTime>()
        val seen = HashSet<PlanTime>()
        for (i in 0 until arr.length()) {
            // Strict String — NOT optString (which String.valueOf()s numbers/booleans into
            // entries the Swift twin's typed decode would have rejected as non-strings).
            val s = arr.opt(i) as? String ?: continue
            val t = parseHHMM(s) ?: continue
            if (seen.add(t)) out.add(t)
        }
        return out.sorted()
    }

    /** Parse a stored `weekdaysJson` payload into the ISO weekday set. Empty (or malformed)
     *  means EVERY day — the Swift twin treats both identically. */
    fun parseWeekdays(weekdaysJson: String): Set<Int> {
        val arr = runCatching { JSONArray(weekdaysJson) }.getOrNull() ?: return emptySet()
        val out = HashSet<Int>()
        for (i in 0 until arr.length()) {
            // NSNumber bridges JSON booleans to `as? Int` (true→1); org.json keeps them
            // Boolean. Skip booleans on BOTH sides so `[true]` parses identically.
            val raw = arr.opt(i)
            if (raw is Boolean) continue
            if (raw is Number && raw.toInt() in 1..7) out.add(raw.toInt())
        }
        return out
    }

    /** Strict "HH:MM" — exactly two digits, colon, two digits, hour 0-23, minute 0-59.
     *  Pure ASCII so the Swift `Character.wholeNumberValue` + `isASCII` checks agree
     *  byte-for-byte (whole-number unicode digits like '٣' are rejected both sides). */
    fun parseHHMM(s: String): PlanTime? {
        if (s.length != 5 || s[2] != ':') return null
        fun digit(c: Char): Int? = if (c in '0'..'9') c - '0' else null
        val h1 = digit(s[0]) ?: return null
        val h2 = digit(s[1]) ?: return null
        val m1 = digit(s[3]) ?: return null
        val m2 = digit(s[4]) ?: return null
        val hour = h1 * 10 + h2
        val minute = m1 * 10 + m2
        if (hour > 23 || minute > 59) return null
        return PlanTime(hour, minute)
    }

    /** ISO 8601 weekday (1=Mon…7=Sun) from a `java.util.Calendar`-style weekday (1=Sun…7=Sat).
     *  Kept for parity with the Swift `isoWeekday` — `LocalDate.dayOfWeek` already IS ISO on
     *  this side, so the conversion is only used by tests mirroring the oracle. Sun(1)→7,
     *  Mon(2)→1, … Sat(7)→6. */
    fun isoWeekday(fromCalendarWeekday: Int): Int = (fromCalendarWeekday + 5) % 7 + 1

    /** The yyyy-MM-dd day key of an instant in [zone] — the unit `startDay`/`endDay` clip by.
     *  Lexicographic compare IS chronological compare for this format. */
    fun dayKey(of: Long, zone: ZoneId): String =
        Instant.ofEpochSecond(of).atZone(zone).toLocalDate().toString()

    /** Spec FR-04 core: the unix-second instants this (times × weekdays) grid fires at,
     *  strictly after [from], scanning [horizonDays] local days starting at [from]'s own day
     *  (day 0 included — its earlier times just fall before [from] and filter out).
     *
     *  - [rawTimes]: "HH:MM" strings; invalid entries are ignored.
     *  - [weekdays]: ISO weekday numbers; EMPTY = every day.
     *  - Days are walked by `LocalDate.plusDays` — calendar math, so a 23- or 25-hour DST day
     *    still lands each "HH:MM" on the right wall-clock reading (java.time resolves a
     *    non-existent wall time forward by the gap, matching Foundation's `date(from:)`). */
    fun nextOccurrences(
        times: List<String>,
        weekdays: Set<Int>,
        from: Long,
        horizonDays: Int,
        zone: ZoneId = ZoneId.systemDefault(),
    ): List<Long> {
        val planTimes = times.mapNotNull { parseHHMM(it) }.sorted()
        if (planTimes.isEmpty() || horizonDays <= 0) return emptyList()
        val validWeekdays = weekdays.filter { it in 1..7 }.toSet()

        val fromDate = Instant.ofEpochSecond(from).atZone(zone).toLocalDate()
        val out = mutableListOf<Long>()
        for (d in 0 until horizonDays) {
            val day = fromDate.plusDays(d.toLong())
            val iso = day.dayOfWeek.value   // java.time DayOfWeek IS ISO 8601 (1=Mon..7=Sun)
            if (validWeekdays.isEmpty() || iso in validWeekdays) {
                for (t in planTimes) {
                    val ts = ZonedDateTime.of(day, LocalTime.of(t.hour, t.minute), zone).toEpochSecond()
                    if (ts > from) out.add(ts)
                }
            }
        }
        return out
    }

    /** The plan-level wrapper the schedulers call: decode the stored JSON encodings, run the
     *  grid, then clip each instant to the plan's `[startDay, endDay]` day-key window (endDay
     *  null = unbounded). A plan starting tomorrow contributes nothing today; a finished plan
     *  contributes nothing at all — the materializer and the reminder set agree because they
     *  both read through here. Swift twin: `planOccurrences`. */
    fun planOccurrences(
        timesJson: String,
        weekdaysJson: String,
        startDay: String,
        endDay: String?,
        from: Long,
        horizonDays: Int,
        zone: ZoneId = ZoneId.systemDefault(),
    ): List<Long> {
        val instants = nextOccurrences(
            times = parseTimes(timesJson).map { "%02d:%02d".format(it.hour, it.minute) },
            weekdays = parseWeekdays(weekdaysJson),
            from = from,
            horizonDays = horizonDays,
            zone = zone,
        )
        return instants.filter { ts ->
            val day = dayKey(ts, zone)
            day >= startDay && (endDay == null || day <= endDay)
        }
    }
}
