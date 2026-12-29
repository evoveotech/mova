package com.mova.analytics

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/**
 * Shared decisions for the scheduled-session ledger — the Kotlin twin of Swift `Plans` in
 * `Packages/StrandAnalytics/Sources/StrandAnalytics/PlanSchedule.swift` (spec 028, F2 of
 * FORGE_PORT_FEATURES). Both platforms must answer the same way.
 *
 * `DONE` has two honest sources and they never fight: a stored `done` is the wearer's explicit
 * claim (no workout required), while a *derived* done comes from an unclaimed workout on the
 * day — computed on read, never written back, so the `workout` table stays the sole authority
 * and deleting a workout re-opens the session.
 */
object ScheduledPlan {

    /** Where a stored entry stands. [token] is the string stored in `scheduledSession.status`,
     *  byte-identical with Swift's rawValue. */
    enum class Status(val token: String) {
        PLANNED("planned"), MOVED("moved"), SKIPPED("skipped"), DONE("done");

        /** Whether the entry is still to do — mirrors Swift's `ScheduledSession.Status.isOpen`. */
        val isOpen: Boolean get() = this == PLANNED || this == MOVED

        companion object {
            fun fromToken(token: String): Status? = entries.firstOrNull { it.token == token }
        }
    }

    /** One `scheduledSession` row — the dated commitment "program X on day Y".
     *  Swift twin: `ScheduledSession`. */
    data class Session(
        val id: String,
        /** The `liftPlan` the session was scheduled under, or null for an ad-hoc session. */
        val planId: String?,
        /** The `liftProgram` the session runs. */
        val programId: String,
        /** "yyyy-MM-dd", the local day the entry is for. */
        val day: String,
        /** The program's name at schedule time — a rename later must not rewrite the commitment. */
        val title: String,
        val status: Status,
        /** The day the entry was first planned for, once it moved; kept across further moves. */
        val movedFrom: String?,
        /** Unix seconds. */
        val createdAt: Long,
        val updatedAt: Long,
    )

    /** A session with its reconcile answers — what the wearer sees.
     *  Swift twin: `ResolvedScheduled`. */
    data class Resolved(
        val session: Session,
        /** Stored status, or `done` when an open row claimed a same-day workout. */
        val effectiveStatus: Status,
        /** Still open and its day already passed — presentational only, never stored. */
        val isOverdue: Boolean,
    )

    /** One plan's "planned vs done" rollup. Swift twin: `PlanSummary`. */
    data class Summary(val total: Int, val done: Int)

    /** "yyyy-MM-dd" of [ts] (unix seconds) in [zoneId]; an unparseable zone falls back to UTC —
     *  the store only writes real zones, so the fallback only ever shows up in tests.
     *  Swift twin: `Plans.dayKey`. */
    fun dayKey(ts: Long, zoneId: String): String {
        val zone = try { ZoneId.of(zoneId) } catch (_: Exception) { ZoneId.of("UTC") }
        // atZone(..).toLocalDate() — LocalDate.ofInstant is an API-34-only factory on minSdk 26.
        return Instant.ofEpochSecond(ts).atZone(zone).toLocalDate().toString()
    }

    /** A new `planned` entry. The id is caller-supplied (UUID text) so both platforms mint the
     *  same stored value under the same caller. Swift twin: `Plans.scheduled`. */
    fun scheduled(id: String, programId: String, planId: String?, day: String,
                  title: String, now: Long): Session =
        Session(id, planId, programId, day, title, Status.PLANNED, null, now, now)

    /** A move keeps the day the entry was first planned for: `movedFrom` is set on the first move
     *  and never overwritten. Moving revives a skipped row; moving a stored `done` is not offered
     *  by the surfaces (the store leaves the row untouched). Swift twin: `Plans.moved`. */
    fun moved(s: Session, toDay: String, now: Long): Session =
        s.copy(day = toDay, status = Status.MOVED, movedFrom = s.movedFrom ?: s.day,
               updatedAt = now)

    /** Swift twin: `Plans.skipped`. */
    fun skipped(s: Session, now: Long): Session =
        s.copy(status = Status.SKIPPED, updatedAt = now)

    /** The wearer's explicit claim — done even when no workout was recorded.
     *  Swift twin: `Plans.completed`. */
    fun completed(s: Session, now: Long): Session =
        s.copy(status = Status.DONE, updatedAt = now)

    /** A skipped entry put back on the plan for its current day: fresh `planned`, `movedFrom`
     *  cleared — the wearer recommits to the day it now sits on. Swift twin: `Plans.resumed`. */
    fun resumed(s: Session, now: Long): Session =
        s.copy(status = Status.PLANNED, movedFrom = null, updatedAt = now)

    /** The reconcile rule: an open session counts done when a recorded workout shares its local
     *  day, and one workout completes at most one session — claimed by the earliest-created open
     *  row on that day (tie-break id), matching the fork's consume-once order. Callers pass the
     *  workout day keys already resolved (`dayKey(startTs, zoneId)` per retained row) and today's
     *  key, so the rule itself is timezone-free. Swift twin: `Plans.reconcile`. */
    fun reconcile(sessions: List<Session>, workoutDayKeys: List<String>,
                  today: String): List<Resolved> {
        val available = workoutDayKeys.groupingBy { it }.eachCount().toMutableMap()
        val ordered = sessions.sortedWith(
            compareBy<Session> { it.day }.thenBy { it.createdAt }.thenBy { it.id })
        val claimed = mutableSetOf<String>()
        for (session in ordered) {
            if (!session.status.isOpen) continue
            val left = available[session.day] ?: 0
            if (left > 0) {
                available[session.day] = left - 1
                claimed.add(session.id)
            }
        }
        return sessions.map { session ->
            val wasClaimed = session.status.isOpen && session.id in claimed
            Resolved(
                session = session,
                effectiveStatus = if (wasClaimed) Status.DONE else session.status,
                isOverdue = session.status.isOpen && !wasClaimed && session.day < today,
            )
        }
    }

    /** "N of M done" per plan — keyed by planId; ad-hoc rows (null) are not attributed to any
     *  plan. Counts use effective statuses, so the reconcile must run first.
     *  Swift twin: `Plans.planSummary`. */
    fun planSummary(resolved: List<Resolved>): Map<String, Summary> {
        val summaries = mutableMapOf<String, Summary>()
        for (entry in resolved) {
            val planId = entry.session.planId ?: continue
            val s = summaries[planId] ?: Summary(0, 0)
            summaries[planId] = Summary(
                total = s.total + 1,
                done = s.done + if (entry.effectiveStatus == Status.DONE) 1 else 0,
            )
        }
        return summaries
    }
}
