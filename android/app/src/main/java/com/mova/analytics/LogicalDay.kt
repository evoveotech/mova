package com.mova.analytics

import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId

/**
 * The logical day: the calendar date of `now`, or the date before while the local clock reads
 * earlier than the rollover hour, so the small hours after midnight still read as the day before.
 * The ONE definition of MOVA's food day boundary: every "which day does this entry belong to" for
 * `foodEntry` goes through here.
 *
 * Swift twin: `Packages/StrandAnalytics/…/LogicalDay.swift`.
 * noop_forge source: `Packages/StrandCore/…/LogicalDay.swift`.
 */
object LogicalDay {

    /** The hour the LOGICAL day rolls (04:00 local). Between midnight and this hour, the day
     *  before still reads. Swift twin: `LogicalDay.rolloverHour`. */
    const val ROLLOVER_HOUR = 4

    /** The logical day of [now], as noon of that day in [zone]. Read only its calendar date,
     *  never its time.
     *
     *  The boundary is the local wall clock, not elapsed time: subtracting four hours of seconds
     *  put 04:00–05:00 on a spring-forward day on the day before, and 03:00–04:00 on a fall-back
     *  day on the new day. Noon is the anchor because daylight-saving changes happen overnight,
     *  so noon is hours from the nearest one and a one-hour shift around it stays on the same
     *  date.
     *  Swift twin: `LogicalDay.date`. */
    fun date(now: Instant, rolloverHour: Int = ROLLOVER_HOUR,
             zone: ZoneId = ZoneId.systemDefault()): Instant {
        val zoned = now.atZone(zone)
        var logicalStart = zoned.toLocalDate()
        if (zoned.hour < rolloverHour) logicalStart = logicalStart.minusDays(1)
        return logicalStart.atTime(12, 0).atZone(zone).toInstant()
    }

    /** `yyyy-MM-dd` key for the logical day of [now]. Also the day a logged entry belongs to: a
     *  bite at 01:30 counts to the evening before, one at 04:30 to the new day.
     *  Swift twin: `LogicalDay.key`. */
    fun key(now: Instant, rolloverHour: Int = ROLLOVER_HOUR,
            zone: ZoneId = ZoneId.systemDefault()): String =
        date(now, rolloverHour, zone).atZone(zone).toLocalDate().toString()

    /** The moment with [time]'s clock time that belongs to the logical day [onDay]: a clock time
     *  before the rollover lies on the calendar date AFTER the day key. A time picked onto a day
     *  stays on that day this way, where "01:00 on the 3rd" would otherwise belong to the 2nd.
     *  Null for a key that is not a day.
     *  Swift twin: `LogicalDay.moment`. */
    fun moment(onDay: String, timeOf: Instant, zone: ZoneId = ZoneId.systemDefault(),
               rolloverHour: Int = ROLLOVER_HOUR): Instant? {
        val parts = DayKeyNumbers.of(onDay)
        if (parts.size != 3) return null
        val clock = timeOf.atZone(zone)
        val hour = clock.hour
        var date = LocalDate.of(parts[0], parts[1], parts[2])
        if (hour < rolloverHour) date = date.plusDays(1)
        return date.atTime(LocalTime.of(hour, clock.minute, clock.second)).atZone(zone).toInstant()
    }
}

/**
 * The one reading of a `yyyy-MM-dd` day key into its numbers — a month outside 1 to 12, a day past
 * the month's end, a fourth field or a field of the wrong length gives no numbers at all (empty
 * array, not null, keeps every caller's `parts.size == 3` the one check).
 * Swift twin: `DayKeyNumbers`.
 */
object DayKeyNumbers {

    /** `[year, month, day]` of a real Gregorian day, or an empty array for anything else.
     *  Swift twin: `DayKeyNumbers.of`. */
    fun of(key: String): IntArray {
        val fields = key.split("-")
        if (fields.size != 3) return intArrayOf()
        if (!fields.all { it.isNotEmpty() && it.all { c -> c in '0'..'9' } }) return intArrayOf()
        if (fields[0].length != 4 || fields[1].length > 2 || fields[2].length > 2) return intArrayOf()
        val year = fields[0].toIntOrNull() ?: return intArrayOf()
        val month = fields[1].toIntOrNull() ?: return intArrayOf()
        val day = fields[2].toIntOrNull() ?: return intArrayOf()
        if (year !in 1..9999 || month !in 1..12 || day < 1 || day > daysIn(month, year)) {
            return intArrayOf()
        }
        return intArrayOf(year, month, day)
    }

    /** Days in a Gregorian month, leap years included. Swift twin: `DayKeyNumbers.daysIn`. */
    internal fun daysIn(month: Int, year: Int): Int = when (month) {
        2 -> if ((year % 4 == 0 && year % 100 != 0) || year % 400 == 0) 29 else 28
        4, 6, 9, 11 -> 30
        else -> 31
    }
}
