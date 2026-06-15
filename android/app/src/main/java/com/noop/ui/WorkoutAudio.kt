package com.noop.ui

import android.content.Context
import android.speech.tts.TextToSpeech
import java.util.Locale
import kotlin.math.roundToInt

data class WorkoutAudioSettings(
    val enabled: Boolean = false,
    val speakDistance: Boolean = true,
    val speakPace: Boolean = true,
    val speakAvgHr: Boolean = true,
    val speakZone: Boolean = true,
    val speakEndSummary: Boolean = true,
)

object WorkoutAudioPrefs {
    private const val KEY_ENABLED = "noop.workoutAudio.enabled"
    private const val KEY_SPEAK_DISTANCE = "noop.workoutAudio.speakDistance"
    private const val KEY_SPEAK_PACE = "noop.workoutAudio.speakPace"
    private const val KEY_SPEAK_AVG_HR = "noop.workoutAudio.speakAvgHr"
    private const val KEY_SPEAK_ZONE = "noop.workoutAudio.speakZone"
    private const val KEY_SPEAK_END_SUMMARY = "noop.workoutAudio.speakEndSummary"

    fun read(context: Context): WorkoutAudioSettings {
        val prefs = NoopPrefs.of(context)
        return WorkoutAudioSettings(
            enabled = prefs.getBoolean(KEY_ENABLED, false),
            speakDistance = prefs.getBoolean(KEY_SPEAK_DISTANCE, true),
            speakPace = prefs.getBoolean(KEY_SPEAK_PACE, true),
            speakAvgHr = prefs.getBoolean(KEY_SPEAK_AVG_HR, true),
            speakZone = prefs.getBoolean(KEY_SPEAK_ZONE, true),
            speakEndSummary = prefs.getBoolean(KEY_SPEAK_END_SUMMARY, true),
        )
    }

    fun setEnabled(context: Context, enabled: Boolean) {
        NoopPrefs.of(context).edit().putBoolean(KEY_ENABLED, enabled).apply()
    }

    fun setSpeakDistance(context: Context, enabled: Boolean) {
        NoopPrefs.of(context).edit().putBoolean(KEY_SPEAK_DISTANCE, enabled).apply()
    }

    fun setSpeakPace(context: Context, enabled: Boolean) {
        NoopPrefs.of(context).edit().putBoolean(KEY_SPEAK_PACE, enabled).apply()
    }

    fun setSpeakAvgHr(context: Context, enabled: Boolean) {
        NoopPrefs.of(context).edit().putBoolean(KEY_SPEAK_AVG_HR, enabled).apply()
    }

    fun setSpeakZone(context: Context, enabled: Boolean) {
        NoopPrefs.of(context).edit().putBoolean(KEY_SPEAK_ZONE, enabled).apply()
    }

    fun setSpeakEndSummary(context: Context, enabled: Boolean) {
        NoopPrefs.of(context).edit().putBoolean(KEY_SPEAK_END_SUMMARY, enabled).apply()
    }
}

object WorkoutAudioFormatter {
    fun splitDistanceMeters(system: UnitSystem): Double =
        if (system == UnitSystem.IMPERIAL) 1609.344 else 1000.0

    fun splitLabel(system: UnitSystem): String =
        if (system == UnitSystem.IMPERIAL) "mile" else "kilometer"

    fun totalDistanceSpeech(distanceM: Double, system: UnitSystem): String {
        val value =
            if (system == UnitSystem.IMPERIAL) UnitFormatter.kmToMiles(distanceM / 1000.0)
            else distanceM / 1000.0
        val rounded = String.format(Locale.US, "%.2f", value).trimEnd('0').trimEnd('.')
        val noun = if (value < 1.5) splitLabel(system) else splitLabel(system) + "s"
        return "$rounded $noun total"
    }

    fun paceSpeech(paceSecPerKm: Double, system: UnitSystem): String {
        val secs = if (system == UnitSystem.IMPERIAL) {
            paceSecPerKm / UnitFormatter.MILES_PER_KILOMETER
        } else {
            paceSecPerKm
        }
        return "${durationSpeech(secs)} per ${splitLabel(system)}"
    }

    fun summaryPaceSpeech(distanceM: Double, durationS: Double, system: UnitSystem): String? {
        if (distanceM <= 0.0 || durationS <= 0.0) return null
        val secPerKm = durationS / (distanceM / 1000.0)
        return paceSpeech(secPerKm, system)
    }

    fun zoneSpeech(zone: Int): String = if (zone in 1..5) "heart rate in zone $zone" else "below zone 1"

    fun durationSpeech(seconds: Double): String {
        val total = seconds.roundToInt().coerceAtLeast(0)
        val minutes = total / 60
        val secs = total % 60
        return when {
            minutes > 0 && secs > 0 -> "$minutes minutes and $secs seconds"
            minutes > 0 -> "$minutes minutes"
            else -> "$secs seconds"
        }
    }

    fun spokenParts(
        settings: WorkoutAudioSettings,
        distanceM: Double,
        paceSecPerKm: Double?,
        avgHr: Int?,
        zone: Int,
        system: UnitSystem,
    ): List<String> = buildList {
        if (settings.speakDistance) add(totalDistanceSpeech(distanceM, system))
        if (settings.speakPace && paceSecPerKm != null && paceSecPerKm.isFinite() && paceSecPerKm > 0.0) {
            add(paceSpeech(paceSecPerKm, system))
        }
        if (settings.speakAvgHr && avgHr != null && avgHr > 0) add("average heart rate $avgHr beats per minute")
        if (settings.speakZone) add(zoneSpeech(zone))
    }

    fun defaultSplitMessage(
        settings: WorkoutAudioSettings,
        distanceM: Double,
        paceSecPerKm: Double?,
        avgHr: Int?,
        zone: Int,
        system: UnitSystem,
    ): String {
        val parts = spokenParts(settings, distanceM, paceSecPerKm, avgHr, zone, system)
        if (parts.isEmpty()) return "Workout checkpoint."
        return buildString {
            append("Workout checkpoint. ")
            append(parts.joinToString(". "))
            append('.')
        }
    }

    fun defaultEndSummary(
        settings: WorkoutAudioSettings,
        sport: String,
        distanceM: Double?,
        durationS: Double?,
        avgHr: Int?,
        peakHr: Int?,
        system: UnitSystem,
    ): String {
        val parts = ArrayList<String>()
        distanceM?.takeIf { it > 0.0 }?.let { parts += totalDistanceSpeech(it, system) }
        if (settings.speakPace && distanceM != null && durationS != null) {
            summaryPaceSpeech(distanceM, durationS, system)?.let { parts += "average pace $it" }
        }
        if (settings.speakAvgHr && avgHr != null && avgHr > 0) parts += "average heart rate $avgHr beats per minute"
        peakHr?.takeIf { it > 0 }?.let { parts += "peak heart rate $it beats per minute" }
        return if (parts.isEmpty()) {
            "$sport session complete."
        } else {
            "$sport session complete. ${parts.joinToString(". ")}."
        }
    }
}

class WorkoutAudioAnnouncer(context: Context) : TextToSpeech.OnInitListener {
    private val appContext = context.applicationContext
    @Volatile private var ready = false
    private var tts: TextToSpeech? = TextToSpeech(appContext, this)

    override fun onInit(status: Int) {
        ready = status == TextToSpeech.SUCCESS
        if (ready) {
            tts?.language = Locale.US
            tts?.setSpeechRate(1.0f)
        }
    }

    fun speak(text: String) {
        if (!ready || text.isBlank()) return
        tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "noop-workout-${System.currentTimeMillis()}")
    }

    fun shutdown() {
        tts?.stop()
        tts?.shutdown()
        tts = null
        ready = false
    }
}
