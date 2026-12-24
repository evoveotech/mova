package com.mova.ingest

import com.mova.analytics.recommendation.DailyRecommendations.Night
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneOffset
import java.time.format.DateTimeParseException
import java.util.Locale
import kotlin.math.roundToInt

/** Join the raw rows before the importer projects them into date-keyed tables. */
internal fun recommendationNights(cycles: CsvTable, sleeps: CsvTable, sourceId: String): List<Night> {
    val mainSleeps = sleeps.rows.mapNotNull { row ->
        if (row.bool("nap") != false) return@mapNotNull null
        val start = row.evidenceTime("sleep_onset")?.toInstant() ?: return@mapNotNull null
        val cycle = row.evidenceTime("cycle_start_time")?.toInstant() ?: return@mapNotNull null
        val wake = row.evidenceTime("wake_onset")?.toInstant() ?: return@mapNotNull null
        if (start >= wake) return@mapNotNull null
        (cycle to wake) to (start to row.double("asleep_duration_min"))
    }.groupBy({ it.first }, { it.second })

    val cycleNights = cycles.rows.mapNotNull { row ->
        val wake = row.evidenceTime("wake_onset") ?: return@mapNotNull null
        val day = wake.toLocalDate()
        val end = wake.toInstant()
        val cycle = row.evidenceTime("cycle_start_time")?.toInstant()
        val match = cycle?.let { mainSleeps[it to end]?.distinct()?.singleOrNull() }
        val minutes = row.double("asleep_duration_min").positiveEvidence()
        val sleepMinutes = match?.second.positiveEvidence()
        val expectedStart = row.cell("sleep_onset")?.let { row.evidenceTime("sleep_onset")?.toInstant() }
        val night = match?.takeIf { row.cell("sleep_onset") == null || expectedStart == it.first }
            ?.let { (start, _) ->
                Night(
                    sourceId = sourceId,
                    wakeDay = day,
                    startedAt = start,
                    endedAt = end,
                    asleepMinutes = minutes?.takeIf { sleepMinutes == null || sleepMinutes == it },
                    needMinutes = row.double("sleep_need_min").positiveEvidence(),
                    hrv = row.double("heart_rate_variability_ms", "heart_rate_variability_rmssd_ms").positiveEvidence(),
                    restingHr = row.double("resting_heart_rate_bpm", "resting_heart_rate")
                        .positiveEvidence()?.roundToInt(),
                )
            }
        Triple(day, cycle, night)
    }
    return cycleNights.distinct().groupBy { it.first }.values.mapNotNull { it.singleOrNull()?.third }
}

private fun Double?.positiveEvidence(): Double? = this?.takeIf { it.isFinite() && it > 0 }

private fun Map<String, String>.evidenceTime(key: String): OffsetDateTime? {
    val raw = cell(key)?.replace(' ', 'T') ?: return null
    val zone = cell("cycle_timezone")?.uppercase(Locale.ROOT)
    val offset = when (zone) {
        null -> null
        "UTC", "GMT", "Z" -> ZoneOffset.UTC
        else -> try {
            ZoneOffset.of(zone.removePrefix("UTC").removePrefix("GMT"))
        } catch (_: java.time.DateTimeException) {
            return null
        }
    }
    val timestamp = try {
        OffsetDateTime.parse(raw)
    } catch (_: DateTimeParseException) {
        if (offset == null) return null
        try {
            LocalDateTime.parse(raw).atOffset(offset)
        } catch (_: DateTimeParseException) {
            return null
        }
    }
    return if (offset == null) timestamp else timestamp.withOffsetSameInstant(offset)
}
