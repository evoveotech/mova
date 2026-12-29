package com.mova.data

import androidx.room.Dao
import androidx.room.Query
import androidx.room.Upsert
import com.mova.analytics.ScheduledPlan
import java.time.Instant
import java.util.UUID
import kotlinx.coroutines.flow.Flow

/** Room half of `scheduledSession` — twin of GRDB `ScheduledSessionStore.swift` (v52 / Room 45). */
@Dao
interface ScheduledSessionDao {
    /** Entries from [from] through [to] (inclusive `yyyy-MM-dd` keys), day order — the window the
     *  Workout surfaces render. Swift twin: `WhoopStore.scheduledSessions(from:to:)`. */
    @Query("SELECT * FROM scheduledSession WHERE day >= :from AND day <= :to ORDER BY day, createdAt, id")
    suspend fun window(from: String, to: String): List<ScheduledSessionRow>

    /** Same window as a stream, so a completed workout re-renders the Planned section by itself.
     *  No Swift counterpart: GRDB callers re-query on change instead of collecting a Flow. */
    @Query("SELECT * FROM scheduledSession WHERE day >= :from AND day <= :to ORDER BY day, createdAt, id")
    fun windowFlow(from: String, to: String): Flow<List<ScheduledSessionRow>>

    /** One entry by id. Swift twin: `WhoopStore.scheduledSession(id:)`. */
    @Query("SELECT * FROM scheduledSession WHERE id = :id")
    suspend fun byId(id: String): ScheduledSessionRow?

    /** Every entry, day order — the input the per-plan summary reconciles.
     *  Swift analogue: the no-argument `WhoopStore.scheduledSessions()` overload — the claim
     *  syntax cannot select a zero-arity function over the `(from:to:)` overload, so the pairing
     *  is recorded in `Tools/parity_dispositions.json` instead. */
    @Query("SELECT * FROM scheduledSession ORDER BY day, createdAt, id")
    suspend fun all(): List<ScheduledSessionRow>

    /** Writes a row, replacing one with the same id — the persistence half of every wearer
     *  operation. Swift twin: `WhoopStore.upsertScheduledSession`. */
    @Upsert
    suspend fun put(row: ScheduledSessionRow)

    /** Removes one scheduled entry. Plan/program deletions cascade through the FKs — this is the
     *  wearer's own remove. Swift twin: `WhoopStore.deleteScheduledSession`. */
    @Query("DELETE FROM scheduledSession WHERE id = :id")
    suspend fun deleteById(id: String)

    /** Start times of completed native lift sessions — the reconcile input Android alone needs,
     *  since `finish` writes `liftSession`+`liftSet` and no `workout` row. Apple's twin write of a
     *  `workout` row at the same startTs means the caller's startTs-dedup collapses the pair. */
    @Query("SELECT DISTINCT startTs FROM liftSession WHERE endTs IS NOT NULL AND importKey = ''")
    suspend fun nativeLiftStarts(): List<Long>

    /** Start times of the device's `workout` rows — the reconcile input both platforms share.
     *  Callers that already hold the retained history (WorkoutsScreen's `allRows`) may pass those
     *  startTs to [ScheduledSessionStore.resolve] instead of issuing this query.
     *  Swift twin: `Repository.workoutRows` feeding `recordedDayKeys`. */
    @Query("SELECT DISTINCT startTs FROM workout WHERE deviceId = :deviceId")
    suspend fun workoutStarts(deviceId: String): List<Long>
}

/**
 * Wearer operations over `scheduledSession` — every transition runs the pure `ScheduledPlan`
 * twin so the stored rows are byte-identical with what the Apple facade persists.
 * Kotlin analogue of Swift's `Repository` scheduled-session facade.
 */
internal class ScheduledSessionStore(
    private val db: WhoopDatabase,
    private val now: () -> Long = { Instant.now().epochSecond },
) {
    private val dao = db.scheduledSessionDao()

    fun windowFlow(from: String, to: String) = dao.windowFlow(from, to)
    suspend fun window(from: String, to: String) = dao.window(from, to)
    suspend fun all() = dao.all()
    suspend fun byId(id: String) = dao.byId(id)
    suspend fun nativeLiftStarts() = dao.nativeLiftStarts()
    suspend fun workoutStarts(deviceId: String) = dao.workoutStarts(deviceId)

    /** `ScheduledPlan.reconcile` over [rows]: [workoutStarts] ∪ `nativeLiftStarts`, deduped by
     *  startTs, resolved to day keys in [zoneId] against today.
     *  Swift twin: `Repository.resolvedScheduled(from:to:)` — `recordedDayKeys` does the same
     *  union-and-day-key assembly on the Apple side. */
    suspend fun resolve(
        rows: List<ScheduledSessionRow>,
        workoutStarts: Collection<Long>,
        zoneId: String,
    ): List<ScheduledPlan.Resolved> {
        val starts = workoutStarts.toMutableSet()
        starts += dao.nativeLiftStarts()
        val keys = starts.map { ScheduledPlan.dayKey(it, zoneId) }
        return ScheduledPlan.reconcile(rows.mapNotNull { it.toSession() }, keys,
                                       ScheduledPlan.dayKey(now(), zoneId))
    }

    /** `ScheduledPlan.scheduled` — a new `planned` row, `title` snapshotted from the program.
     *  Swift twin: `Repository.scheduleProgram`. */
    suspend fun schedule(program: LiftProgramRow, day: String, planId: String?): ScheduledSessionRow {
        val stamp = now()
        val row = ScheduledPlan.scheduled(
            id = UUID.randomUUID().toString(), programId = program.id, planId = planId,
            day = day, title = program.name, now = stamp,
        ).toRow()
        dao.put(row)
        return row
    }

    /** `ScheduledPlan.moved` — keeps the first planned day in `movedFrom`; revives a skipped row.
     *  A stored `done` row is left untouched. Swift twin: `Repository.moveScheduled`. */
    suspend fun move(id: String, toDay: String): ScheduledSessionRow? {
        val row = dao.byId(id) ?: return null
        val session = row.toSession() ?: return null
        if (session.status == ScheduledPlan.Status.DONE) return row
        val next = ScheduledPlan.moved(session, toDay, now()).toRow()
        dao.put(next)
        return next
    }

    /** `ScheduledPlan.skipped`. Swift twin: `Repository.skipScheduled`. */
    suspend fun skip(id: String): ScheduledSessionRow? = transition(id) { ScheduledPlan.skipped(it, now()) }

    /** `ScheduledPlan.completed` — the wearer's explicit claim, no workout required.
     *  Swift twin: `Repository.completeScheduled`. */
    suspend fun markDone(id: String): ScheduledSessionRow? = transition(id) { ScheduledPlan.completed(it, now()) }

    /** `ScheduledPlan.resumed` — a skipped row back to `planned` on its current day.
     *  Swift twin: `Repository.resumeScheduled`. */
    suspend fun resume(id: String): ScheduledSessionRow? = transition(id) { ScheduledPlan.resumed(it, now()) }

    /** `ScheduledSessionDao.deleteById`. Swift twin: `Repository.deleteScheduled`. */
    suspend fun remove(id: String) = dao.deleteById(id)

    /** Applies a pure transition and persists — the read-modify-write the Swift facade spells out
     *  in `Repository.transition`. Swift twin: `Repository.transition`. */
    private suspend fun transition(
        id: String,
        apply: (ScheduledPlan.Session) -> ScheduledPlan.Session,
    ): ScheduledSessionRow? {
        val session = dao.byId(id)?.toSession() ?: return null
        val next = apply(session).toRow()
        dao.put(next)
        return next
    }

    /** Row → pure session. Swift twin: `Repository.scheduledSession` (the `ScheduledSession`
     *  projection in RepositoryPlans.swift). */
    private fun ScheduledSessionRow.toSession(): ScheduledPlan.Session? =
        ScheduledPlan.Status.fromToken(status)?.let { status ->
            ScheduledPlan.Session(id, planId, programId, day, title, status, movedFrom,
                                  createdAt, updatedAt)
        }

    private fun ScheduledPlan.Session.toRow(): ScheduledSessionRow =
        ScheduledSessionRow(id, planId, programId, day, title, status.token, movedFrom,
                            createdAt, updatedAt)
}
