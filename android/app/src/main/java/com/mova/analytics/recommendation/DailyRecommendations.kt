package com.mova.analytics.recommendation

import com.mova.analytics.Baselines
import com.mova.analytics.ReadinessEngine
import com.mova.data.DailyMetric
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlin.math.ln
import kotlin.math.roundToInt

internal object DailyRecommendations {
    const val VERSION = 1

    /** A source adapter must establish cycle identity and reject ambiguous observations. */
    data class Night(
        val sourceId: String,
        val wakeDay: LocalDate,
        val startedAt: Instant,
        val endedAt: Instant,
        val asleepMinutes: Double?,
        val needMinutes: Double?,
        val hrv: Double?,
        val restingHr: Int?,
    )

    sealed interface Result {
        data object Insufficient : Result
        data object NoMatch : Result
        data class SleepOpportunity(val night: Night) : Result
        data class ActivityCheckIn(
            val night: Night,
            val baselineStart: LocalDate,
            val baselineEnd: LocalDate,
            val hrv: ReadinessEngine.Evidence.MetricVsBaseline,
            val restingHr: ReadinessEngine.Evidence.MetricVsBaseline,
        ) : Result
    }

    fun evaluate(
        asOf: Instant,
        zone: ZoneId,
        guidanceDay: LocalDate,
        observations: List<Night>,
    ): Result {
        val usableNights = observations.filter {
            it.startedAt < it.endedAt && it.endedAt <= asOf && it.endedAt.atZone(zone).toLocalDate() == it.wakeDay
        }.distinct()
        val current = usableNights.singleOrNull { it.wakeDay == guidanceDay }
            ?: return Result.Insufficient
        // A competing future or differently attributed row makes the current join ambiguous.
        if (observations.filter { it.wakeDay == guidanceDay }.distinct().size != 1) {
            return Result.Insufficient
        }

        val sessionMinutes = Duration.between(current.startedAt, current.endedAt).seconds / 60.0
        val asleep = current.asleepMinutes?.takeIf { it > 0 && it <= sessionMinutes }
        val need = current.needMinutes?.takeIf { it.isFinite() && it > 0 }
        val sleepResolved = asleep != null && need != null
        if (asleep != null && need != null && asleep.roundToInt() < need.roundToInt()) {
            return Result.SleepOpportunity(current)
        }

        val baselineStart = guidanceDay.minusDays(30)
        val baselineEnd = guidanceDay.minusDays(1)
        val history = usableNights
            .filter { it.sourceId == current.sourceId && it.wakeDay in baselineStart..baselineEnd }
            .groupBy { it.wakeDay }
            .values.mapNotNull { it.singleOrNull() }
        val signals = ReadinessEngine.evaluate(
            (history + current).map { night ->
                DailyMetric(
                    deviceId = night.sourceId,
                    day = night.wakeDay.toString(),
                    avgHrv = night.hrv?.takeIf {
                        val limits = Baselines.readinessHRVLnCfg
                        ln(it) in limits.minVal..limits.maxVal
                    },
                    restingHr = night.restingHr?.takeIf {
                        val limits = Baselines.restingHRCfg
                        it.toDouble() in limits.minVal..limits.maxVal
                    },
                )
            },
            today = guidanceDay.toString(),
        ).signals.associateBy { it.key }
        val hrv = signals["hrv"]
        val restingHr = signals["rhr"]
        val hrvEvidence = hrv?.evidence as? ReadinessEngine.Evidence.MetricVsBaseline
        val restingHrEvidence = restingHr?.evidence as? ReadinessEngine.Evidence.MetricVsBaseline
        if (hrvEvidence == null || restingHrEvidence == null) return Result.Insufficient
        val adverse = setOf(ReadinessEngine.Flag.WATCH, ReadinessEngine.Flag.BAD)
        if (hrv.flag in adverse && restingHr.flag in adverse) {
            return Result.ActivityCheckIn(current, baselineStart, baselineEnd, hrvEvidence, restingHrEvidence)
        }
        return if (sleepResolved) Result.NoMatch else Result.Insufficient
    }
}
