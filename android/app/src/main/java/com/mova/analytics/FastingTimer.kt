package com.mova.analytics

import java.util.Locale
import kotlin.math.max
import kotlin.math.min

/**
 * The fasting timer's pure rules — where a fast stands, how it ends, and what a meal during it
 * means. Database-free: every function takes its inputs; the store layer (`FoodDao`/`FoodStore`)
 * applies what these return.
 *
 * Swift twin: `Packages/StrandAnalytics/…/FastingTimer.swift`.
 * noop_forge source: `Packages/StrandCore/…/Fasting/FastingTimer.swift` — store calls replaced by
 * returned mutations.
 *
 * The analytics layer cannot see `com.mova.data` (the dependency runs the other way), so the
 * window shape these functions read and build is [Fast] — the data layer maps `FastingWindow`
 * rows into it, the same seam `FoodLog.Entry` draws for food entries.
 */
object FastingTimer {

    /** The lengths offered, in hours. Plain choices: none is recommended over another.
     *  Swift twin: `FastingTimer.targetHours`. */
    val TARGET_HOURS: List<Int> = listOf(12, 14, 16, 18, 20, 24)

    /** A fast stopped within this many seconds of its start was a slip of the finger and is not
     *  kept. Swift twin: `FastingTimer.minimumSeconds`. */
    const val MINIMUM_SECONDS = 60L

    /** A meal logged up to this long after "now" still counts as eaten now (a clock a little
     *  ahead on the entry). Swift twin: `FastingTimer.mealSlackSeconds`. */
    const val MEAL_SLACK_SECONDS = 300L

    /** The fields the timer reads and mutates — mirrors the columns `FastingWindow` (Room) /
     *  `FastingWindow` (Swift row) carry.
     *  Swift analogue: the functions taking `FastingWindow` directly. */
    data class Fast(
        val id: String,
        val deviceId: String,
        val startTs: Long,
        /** Null while the fast runs. */
        val endTs: Long? = null,
        val targetMinutes: Long? = null,
        /** The first meal logged during the fast while its question is unanswered. */
        val mealAt: Long? = null,
        /** Whether the end-of-fast question was asked (SQLite 0/1). */
        val endAsked: Boolean = false,
        val createdTs: Long,
    )

    // MARK: - Reading a running fast

    /** Where a running fast stands at `now`. Swift twin: `FastingTimer.Status`. */
    data class Status(
        val id: String,
        val startTs: Long,
        val targetMinutes: Long?,
        val elapsedSeconds: Long,
        /** The moment the chosen length is reached; null without a length. */
        val targetEndTs: Long?,
        /** Time left to the chosen length, 0 once reached; null without a length. */
        val remainingSeconds: Long?,
        val targetReached: Boolean,
        /** "16 h 05", for the elapsed time. */
        val elapsedText: String,
        /** "3 h 55" left, null without a length or once reached. */
        val remainingText: String?,
    )

    /** Where `fast` stands at `now`. Swift twin: `FastingTimer.status`. */
    fun status(fast: Fast, now: Long): Status {
        val elapsed = max(0L, now - fast.startTs)
        val targetEnd = fast.targetMinutes?.let { fast.startTs + it * 60 }
        val remaining = targetEnd?.let { max(0L, it - now) }
        val reached = remaining == 0L
        return Status(
            id = fast.id, startTs = fast.startTs, targetMinutes = fast.targetMinutes,
            elapsedSeconds = elapsed, targetEndTs = targetEnd, remainingSeconds = remaining,
            targetReached = reached, elapsedText = durationText(elapsed),
            remainingText = remaining?.takeIf { it > 0 }?.let { durationText(it) },
        )
    }

    /** A length as hours and two-digit minutes, "16 h 05". The same figure on both phones.
     *  Swift twin: `FastingTimer.durationText`. */
    fun durationText(seconds: Long): String {
        val total = max(0L, seconds) / 60
        return "${total / 60} h " + String.format(Locale.ROOT, "%02d", total % 60)
    }

    // MARK: - Ended fasts

    /** One ended fast as the day's timeline shows it: "Fasted 16 h 10", at the moment it ended.
     *  Swift twin: `FastingTimer.Line`. */
    data class Line(
        val id: String,
        val startTs: Long,
        val endTs: Long,
        val seconds: Long,
        /** "16 h 10". */
        val durationText: String,
    )

    /** The timeline line for `fast`; null while it runs. Swift twin: `FastingTimer.line`. */
    fun line(fast: Fast): Line? {
        val end = fast.endTs ?: return null
        val seconds = max(0L, end - fast.startTs)
        return Line(id = fast.id, startTs = fast.startTs, endTs = end, seconds = seconds,
                    durationText = durationText(seconds))
    }

    /** The window of ended fasts the page reads: `days` days up to `now`.
     *  Swift twin: `FastingTimer.endedRange`. */
    fun endedRange(now: Long, days: Int): Pair<Long, Long> =
        now - max(1, days) * 86_400L to now

    // MARK: - Mutations (returned, not applied)

    /** A fast started at `now` aiming for `targetMinutes` (null — or non-positive — means no
     *  length). Swift twin: `FastingTimer.newFast`. */
    fun newFast(id: String, deviceId: String, now: Long, targetMinutes: Long?): Fast =
        Fast(id = id, deviceId = deviceId, startTs = now,
             targetMinutes = targetMinutes?.takeIf { it > 0 }, createdTs = now)

    /** How ending a fast went. [stopping] only ever answers [Kept]/[Dropped]; [None] (no fast
     *  ran) is what the store layer returns before it calls [stopping].
     *  Swift twin: `FastingTimer.StopOutcome`. */
    sealed interface StopOutcome {
        /** The fast is kept, with its end. */
        data class Kept(val fast: Fast) : StopOutcome

        /** Stopped within `MINIMUM_SECONDS` of its start: removed, as if it never began. */
        data object Dropped : StopOutcome

        /** No fast ran. */
        data object None : StopOutcome
    }

    /** Ends `fast` at `at` (never before its start). [StopOutcome.Dropped] means the caller
     *  removes the row; [StopOutcome.Kept] means the caller saves the returned copy.
     *  Swift twin: `FastingTimer.stopping`. */
    fun stopping(fast: Fast, at: Long): StopOutcome {
        val end = max(at, fast.startTs)
        if (end - fast.startTs < MINIMUM_SECONDS) return StopOutcome.Dropped
        return StopOutcome.Kept(fast.copy(endTs = end, mealAt = null))
    }

    /** The first meal eaten during a fast whose question was not asked yet, kept so the next
     *  screen asks once whether it ended the fast. Returns the fast to save, or null when
     *  nothing changed: the fast was already asked, a meal was already noted, or no logged meal
     *  falls in `[startTs, now + MEAL_SLACK_SECONDS]`.
     *  Swift twin: `FastingTimer.notingMeal`. */
    fun notingMeal(fast: Fast, loggedAt: List<Long>, now: Long): Fast? {
        if (fast.endAsked || fast.mealAt != null) return null
        val first = loggedAt.filter { it in fast.startTs..now + MEAL_SLACK_SECONDS }.minOrNull()
            ?: return null
        return fast.copy(mealAt = min(first, now))
    }

    /** Whether `fast`'s meal question waits to be asked: it still runs, was not asked, and a
     *  meal was noted. Swift twin: `FastingTimer.asksToEnd`. */
    fun asksToEnd(fast: Fast): Boolean =
        fast.endTs == null && !fast.endAsked && fast.mealAt != null

    /** What answering the meal question writes. Swift twin: `FastingTimer.Answer`. */
    data class Answer(
        /** The fast to save (`endAsked` set, `mealAt` cleared). */
        val updated: Fast,
        /** When `endFast` was chosen, the instant to end it at — `min(mealAt ?: now, now)` —
         *  for the caller to run through [stopping] (a sub-minute fast can still drop). */
        val stopAt: Long?,
    )

    /** The wearer's answer: `endAsked` is set either way so a fast is asked once.
     *  Swift twin: `FastingTimer.answering`. */
    fun answering(fast: Fast, endFast: Boolean, now: Long): Answer {
        val mealAt = fast.mealAt ?: now
        val updated = fast.copy(endAsked = true, mealAt = null)
        return Answer(updated = updated, stopAt = if (endFast) min(mealAt, now) else null)
    }
}
