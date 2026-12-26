package com.mova.ui

import android.content.Context
import com.mova.analytics.AutoWorkoutDetector

/**
 * AutoWorkoutPrefs — durable dismissed-span store for the opt-in auto-detect Today card.
 *
 * Byte-mirror of the iOS `Repository.autoDetectDismissedSpans` (UserDefaults key
 * "workouts.autoDetectDismissed"): a flat list of "startSec:endSec" tokens (the detector's integer
 * seconds). The store remains intact for compatibility; candidate filtering now honors it together
 * with the analytics detector's legacy `dismissedWorkout` markers, so neither prior rejection can
 * reappear after the #2187 transition.
 *
 * NON-destructive: this only records that the user said "not this one"; no workout row is ever
 * created or deleted by the auto-detect feature unless the user taps Save.
 */
object AutoWorkoutPrefs {
    private const val FILE = "mova_auto_workout_prefs"
    private const val KEY_DISMISSED = "workouts.autoDetectDismissed"

    /**
     * Hard cap on the dismissed-span set — a backstop so it can't grow without bound even in
     * pathological use. 200 most-recent (by span END) is far more than detection's ~2-day window can
     * ever re-surface; the age prune below normally keeps it much shorter. Mirrors the iOS twin.
     */
    private const val DISMISSED_MAX = 200

    /**
     * Spans whose END is older than this many seconds can never be re-suggested (detection only scans
     * the last ~2 days), so we drop them. 30 days, matching the iOS twin byte-for-byte.
     */
    private const val DISMISSED_MAX_AGE_SEC = 30L * 86_400L

    private fun prefs(ctx: Context) =
        ctx.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)

    /** Token for one auto-detect span — matches the iOS `autoDetectToken` ("startSec:endSec"). */
    fun token(w: AutoWorkoutDetector.DetectedWorkout): String = "${w.startSec}:${w.endSec}"

    /** Parse only the suffix after the last colon, exactly like Swift's pruning path. */
    private fun tokenEnd(token: String): Long? = token.substringAfterLast(':', "").toLongOrNull()

    /**
     * Parse one "startSec:endSec" token to a span, mirroring Swift `WorkoutSource.parseDismissedSpans`:
     * split on ':' omitting empty parts, exactly 2 parts, both parse, end > start. Malformed tokens
     * return null and never suppress.
     */
    internal fun spanFromToken(token: String): Pair<Long, Long>? {
        val parts = token.split(":").filter { it.isNotEmpty() }
        if (parts.size != 2) return null
        val a = parseSwiftInt(parts[0]) ?: return null
        val b = parseSwiftInt(parts[1]) ?: return null
        return if (b > a) a to b else null
    }

    /**
     * Swift `Int(_:)` accepts an optional '+'/'-' sign then digits and rejects whitespace; Kotlin's
     * `toLongOrNull` rejects '+'. Byte-parity requires mirroring the Swift grammar exactly.
     */
    private fun parseSwiftInt(s: String): Long? {
        val negative = s.startsWith("-")
        val digits = if (negative || s.startsWith("+")) s.substring(1) else s
        if (digits.isEmpty() || digits.any { it !in '0'..'9' }) return null
        val v = digits.toLongOrNull() ?: return null
        return if (negative) -v else v
    }

    /**
     * Preserve the published semantics of each dismissal store: both now match by HALF-OPEN INTERVAL
     * OVERLAP via [AutoWorkoutDetector.isSuppressed] (spec 023). The card's SharedPreferences tokens
     * suppress any candidate sharing a second with a dismissed span — a drifted re-detection cannot
     * resurrect it — while two spans that only touch at an endpoint are not treated as the same
     * workout. Malformed card tokens parse to nil and never suppress.
     */
    internal fun isDismissed(
        w: AutoWorkoutDetector.DetectedWorkout,
        legacyTokens: Set<String>,
        detectedSpans: List<Pair<Long, Long>>,
    ): Boolean {
        val cardSpans = legacyTokens.mapNotNull { spanFromToken(it) }
        return AutoWorkoutDetector.isSuppressed(w, cardSpans + detectedSpans)
    }

    /**
     * Prune the dismissed-span set: drop spans whose END is older than ~30 days (they can never be
     * re-suggested anyway), then hard-cap to the [DISMISSED_MAX] most-recent (by END) as a backstop.
     * Malformed tokens are kept (treated as newest) so we never silently lose data on a parse miss.
     * Byte-mirrored in the iOS `Repository.prunedAutoDetectSpans`.
     */
    internal fun prune(spans: Set<String>, now: Long): Set<String> {
        val cutoff = now - DISMISSED_MAX_AGE_SEC
        // Drop anything that aged out; an unparseable token survives the age filter.
        val fresh = spans.filter { token -> (tokenEnd(token) ?: return@filter true) >= cutoff }
        if (fresh.size <= DISMISSED_MAX) return fresh.toSet()
        // Over the cap — keep the most-recent by END (unparseable sort as newest).
        return fresh.sortedByDescending { tokenEnd(it) ?: Long.MAX_VALUE }
            .take(DISMISSED_MAX)
            .toSet()
    }

    /** The set of dismissed span tokens (empty when none). */
    fun dismissed(ctx: Context): Set<String> =
        prefs(ctx).getStringSet(KEY_DISMISSED, emptySet())?.toSet() ?: emptySet()

    /**
     * Record a dismissed span durably. Idempotent (a Set never double-stores a token). Prunes the
     * stored set on every add (drop spans older than ~30 days + hard-cap to 200 most-recent) so it can
     * never grow unbounded. Byte-mirrored in the iOS `Repository.dismissDetectedSuggestion`.
     */
    fun dismiss(ctx: Context, w: AutoWorkoutDetector.DetectedWorkout) {
        dismissSpan(ctx, w.startSec, w.endSec)
    }

    /**
     * Record an explicit span tombstone (spec 023 FR-18): deleting a saved `mova-auto` row routes here
     * so the still-persisted HR evidence can't resurrect the bout on the next scan — neither as a
     * review item nor as a new Auto save. Same prune-on-add contract as [dismiss].
     */
    fun dismissSpan(ctx: Context, startSec: Long, endSec: Long) {
        val cur = dismissed(ctx).toMutableSet()
        if (cur.add("$startSec:$endSec")) {
            // Store a fresh copy — SharedPreferences.getStringSet returns a live instance that must not
            // be mutated in place, so a new set is written back.
            val pruned = prune(cur, System.currentTimeMillis() / 1000L)
            prefs(ctx).edit().putStringSet(KEY_DISMISSED, pruned).apply()
        }
    }
}
