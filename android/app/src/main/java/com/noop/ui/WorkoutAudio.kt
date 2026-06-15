package com.noop.ui

import android.content.Context
import android.speech.tts.TextToSpeech
import com.noop.ai.AiKeyStore
import com.noop.ai.AiProvider
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.floor
import kotlin.math.roundToInt

enum class WorkoutFeedbackStyle(val raw: String) {
    ENCOURAGING("encouraging"),
    STRICT("strict"),
    NEUTRAL("neutral");

    companion object {
        fun fromRaw(raw: String?): WorkoutFeedbackStyle =
            entries.firstOrNull { it.raw == raw } ?: ENCOURAGING
    }
}

enum class WorkoutCoachAttitude(val raw: String) {
    FRIENDLY("friendly"),
    PROFESSIONAL("professional");

    companion object {
        fun fromRaw(raw: String?): WorkoutCoachAttitude =
            entries.firstOrNull { it.raw == raw } ?: FRIENDLY
    }
}

data class WorkoutAudioSettings(
    val enabled: Boolean = false,
    val aiEnabled: Boolean = false,
    val feedbackStyle: WorkoutFeedbackStyle = WorkoutFeedbackStyle.ENCOURAGING,
    val coachAttitude: WorkoutCoachAttitude = WorkoutCoachAttitude.FRIENDLY,
    val speakDistance: Boolean = true,
    val speakPace: Boolean = true,
    val speakAvgHr: Boolean = true,
    val speakZone: Boolean = true,
    val speakEndSummary: Boolean = true,
)

data class WorkoutAudioHistoryEntry(
    val sport: String,
    val startedAtEpochSec: Long,
    val distanceM: Double,
    val avgPaceSecPerKm: Double?,
    val avgHr: Int?,
    val aiClosingFeedback: String? = null,
)

object WorkoutAudioPrefs {
    private const val KEY_ENABLED = "noop.workoutAudio.enabled"
    private const val KEY_AI_ENABLED = "noop.workoutAudio.aiEnabled"
    private const val KEY_FEEDBACK_STYLE = "noop.workoutAudio.feedbackStyle"
    private const val KEY_COACH_ATTITUDE = "noop.workoutAudio.coachAttitude"
    private const val KEY_SPEAK_DISTANCE = "noop.workoutAudio.speakDistance"
    private const val KEY_SPEAK_PACE = "noop.workoutAudio.speakPace"
    private const val KEY_SPEAK_AVG_HR = "noop.workoutAudio.speakAvgHr"
    private const val KEY_SPEAK_ZONE = "noop.workoutAudio.speakZone"
    private const val KEY_SPEAK_END_SUMMARY = "noop.workoutAudio.speakEndSummary"
    private const val KEY_HISTORY = "noop.workoutAudio.history"

    fun read(context: Context): WorkoutAudioSettings {
        val prefs = NoopPrefs.of(context)
        return WorkoutAudioSettings(
            enabled = prefs.getBoolean(KEY_ENABLED, false),
            aiEnabled = prefs.getBoolean(KEY_AI_ENABLED, false),
            feedbackStyle = WorkoutFeedbackStyle.fromRaw(prefs.getString(KEY_FEEDBACK_STYLE, null)),
            coachAttitude = WorkoutCoachAttitude.fromRaw(prefs.getString(KEY_COACH_ATTITUDE, null)),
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

    fun setAiEnabled(context: Context, enabled: Boolean) {
        NoopPrefs.of(context).edit().putBoolean(KEY_AI_ENABLED, enabled).apply()
    }

    fun setFeedbackStyle(context: Context, style: WorkoutFeedbackStyle) {
        NoopPrefs.of(context).edit().putString(KEY_FEEDBACK_STYLE, style.raw).apply()
    }

    fun setCoachAttitude(context: Context, attitude: WorkoutCoachAttitude) {
        NoopPrefs.of(context).edit().putString(KEY_COACH_ATTITUDE, attitude.raw).apply()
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

    fun canUseAiWorkoutFeedback(context: Context): Boolean {
        if (!AiKeyStore.readConsent(context)) return false
        val provider = AiKeyStore.readProvider(context)
        val model = AiKeyStore.readModel(context, provider).trim()
        if (model.isBlank()) return false
        return when (provider) {
            AiProvider.CUSTOM -> AiKeyStore.readCustomConnected(context)
            else -> AiKeyStore.hasKey(context)
        }
    }

    fun history(context: Context): List<WorkoutAudioHistoryEntry> =
        runCatching {
            val raw = NoopPrefs.of(context).getString(KEY_HISTORY, "[]") ?: "[]"
            val arr = JSONArray(raw)
            buildList(arr.length()) {
                for (i in 0 until arr.length()) {
                    val obj = arr.optJSONObject(i) ?: continue
                    add(
                        WorkoutAudioHistoryEntry(
                            sport = obj.optString("sport"),
                            startedAtEpochSec = obj.optLong("startedAtEpochSec"),
                            distanceM = obj.optDouble("distanceM"),
                            avgPaceSecPerKm = obj.optDouble("avgPaceSecPerKm")
                                .takeUnless { it.isNaN() || it <= 0.0 },
                            avgHr = obj.optInt("avgHr").takeIf { it > 0 },
                            aiClosingFeedback = obj.optString("aiClosingFeedback")
                                .takeIf { it.isNotBlank() },
                        ),
                    )
                }
            }
        }.getOrDefault(emptyList())

    fun saveHistoryEntry(context: Context, entry: WorkoutAudioHistoryEntry) {
        val existing = history(context)
            .filterNot { it.sport == entry.sport && it.startedAtEpochSec == entry.startedAtEpochSec }
            .sortedByDescending { it.startedAtEpochSec }
        val next = listOf(entry) + existing
        val arr = JSONArray()
        next.take(20).forEach { item ->
            arr.put(
                JSONObject()
                    .put("sport", item.sport)
                    .put("startedAtEpochSec", item.startedAtEpochSec)
                    .put("distanceM", item.distanceM)
                    .put("avgPaceSecPerKm", item.avgPaceSecPerKm)
                    .put("avgHr", item.avgHr)
                    .put("aiClosingFeedback", item.aiClosingFeedback),
            )
        }
        NoopPrefs.of(context).edit().putString(KEY_HISTORY, arr.toString()).apply()
    }

    fun recentHistoryForSport(
        context: Context,
        sport: String,
        beforeEpochSec: Long,
        limit: Int = 3,
    ): List<WorkoutAudioHistoryEntry> =
        history(context)
            .filter { it.sport.equals(sport, ignoreCase = true) && it.startedAtEpochSec < beforeEpochSec }
            .sortedByDescending { it.startedAtEpochSec }
            .take(limit)
}

object WorkoutAudioFormatter {
    private val dateFormatter: DateTimeFormatter = DateTimeFormatter.ofPattern("d MMM uuuu")

    fun splitDistanceMeters(system: UnitSystem): Double =
        if (system == UnitSystem.IMPERIAL) 1609.344 else 1000.0

    fun splitLabel(system: UnitSystem): String =
        if (system == UnitSystem.IMPERIAL) "mile" else "kilometer"

    fun totalDistanceSpeech(distanceM: Double, system: UnitSystem): String {
        val value = if (system == UnitSystem.IMPERIAL) UnitFormatter.kmToMiles(distanceM / 1000.0) else distanceM / 1000.0
        val rounded = String.format(Locale.US, "%.2f", value).trimEnd('0').trimEnd('.')
        val noun = if (value < 1.5) splitLabel(system) else splitLabel(system) + "s"
        return "$rounded $noun total"
    }

    fun paceSpeech(paceSecPerKm: Double, system: UnitSystem): String {
        val secs = if (system == UnitSystem.IMPERIAL) paceSecPerKm / UnitFormatter.MILES_PER_KILOMETER else paceSecPerKm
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

    fun coachHonorific(sex: String): String? = when (sex.lowercase(Locale.US)) {
        "male" -> "meneer"
        "female" -> "mevrouw"
        else -> null
    }

    fun describePreviousSession(entry: WorkoutAudioHistoryEntry, system: UnitSystem): String {
        val date = Instant.ofEpochSecond(entry.startedAtEpochSec)
            .atZone(ZoneId.systemDefault())
            .toLocalDate()
            .format(dateFormatter)
        val parts = ArrayList<String>()
        parts += "Date: $date"
        parts += "Distance: ${totalDistanceSpeech(entry.distanceM, system)}"
        entry.avgPaceSecPerKm?.let { parts += "Average pace: ${paceSpeech(it, system)}" }
        entry.avgHr?.let { parts += "Average heart rate: $it beats per minute" }
        entry.aiClosingFeedback?.let { parts += "Previous coach closing feedback: $it" }
        return parts.joinToString(". ")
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
