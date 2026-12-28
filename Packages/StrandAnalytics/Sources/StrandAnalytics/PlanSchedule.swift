import Foundation

// MARK: - Scheduled sessions (FORGE_PORT_FEATURES F2 / spec 028)
//
// The thin slice of the fork's plan ledger (`PlannedDay` + `PlannedToday`, noop_forge): a program
// becomes a dated commitment in `scheduledSession`; a recorded `workout` row on the same local day
// completes it. MOVA keeps the fork's consume-once matching and its "ambiguity is never silently
// resolved" rule, and deliberately drops what MOVA's slice has no consumer for: intent/family/zone
// columns, timed ±4h windows, and sport-family guessing.
//
// `done` has two honest sources and they never fight: a stored `done` is the wearer's explicit
// claim (no workout required), while a *derived* done comes from an unclaimed workout on the day —
// computed on read, never written back, so the `workout` table stays the sole authority and
// deleting a workout re-opens the session.

/// One `scheduledSession` row — the dated commitment "program X on day Y".
public struct ScheduledSession: Equatable, Sendable, Identifiable {
    /// Where a stored entry stands. `done` here means the wearer claimed it; a strap- or
    /// app-logged workout completing the day is derived at read time (`Plans.reconcile`).
    public enum Status: String, CaseIterable, Sendable {
        case planned, moved, skipped, done

        /// Whether the entry is still to do.
        public var isOpen: Bool { self == .planned || self == .moved }
    }

    public let id: String
    /// The `liftPlan` the session was scheduled under, or nil for an ad-hoc program session.
    public var planId: String?
    /// The `liftProgram` the session runs.
    public var programId: String
    /// "yyyy-MM-dd", the local day the entry is for.
    public var day: String
    /// The program's name at schedule time — a rename later must not rewrite the commitment.
    public var title: String
    public var status: Status
    /// The day the entry was first planned for, once it moved; kept across further moves.
    public var movedFrom: String?
    /// Unix seconds.
    public var createdAt: Int
    public var updatedAt: Int

    public init(id: String, planId: String?, programId: String, day: String, title: String,
                status: Status, movedFrom: String?, createdAt: Int, updatedAt: Int) {
        self.id = id; self.planId = planId; self.programId = programId; self.day = day
        self.title = title; self.status = status; self.movedFrom = movedFrom
        self.createdAt = createdAt; self.updatedAt = updatedAt
    }
}

/// A session with its reconcile answers — what the wearer sees.
public struct ResolvedScheduled: Equatable, Sendable, Identifiable {
    public var id: String { session.id }
    public let session: ScheduledSession
    /// Stored status, or `done` when an open row claimed a same-day workout.
    public let effectiveStatus: ScheduledSession.Status
    /// Still open and its day already passed — presentational only, never stored.
    public let isOverdue: Bool

    public init(session: ScheduledSession, effectiveStatus: ScheduledSession.Status, isOverdue: Bool) {
        self.session = session; self.effectiveStatus = effectiveStatus; self.isOverdue = isOverdue
    }
}

/// One plan's "planned vs done" rollup.
public struct PlanSummary: Equatable, Sendable {
    /// Non-deleted sessions attributed to the plan (skipped count toward the total — they were
    /// committed, then declined; the wearer reads the honest denominator).
    public var total: Int
    public var done: Int

    public init(total: Int, done: Int) {
        self.total = total; self.done = done
    }
}

/// Shared decisions for the scheduled-session ledger. Both platforms must answer the same way.
/// Kotlin twin: `com.mova.analytics.ScheduledPlan`.
public enum Plans {

    /// "yyyy-MM-dd" of `ts` (unix seconds) in `zoneId`; an unparseable zone falls back to UTC —
    /// the store only writes real zones, so the fallback only ever shows up in tests.
    /// Kotlin twin: `ScheduledPlan.dayKey`
    public static func dayKey(at ts: Int, zoneId: String) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zoneId) ?? TimeZone(secondsFromGMT: 0)!
        let parts = calendar.dateComponents([.year, .month, .day],
                                            from: Date(timeIntervalSince1970: TimeInterval(ts)))
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// A new `planned` entry. The id is caller-supplied (UUID text) so both platforms mint the
    /// same stored value under the same caller.
    /// Kotlin twin: `ScheduledPlan.scheduled`
    public static func scheduled(id: String, programId: String, planId: String?, day: String,
                                 title: String, now: Int) -> ScheduledSession {
        ScheduledSession(id: id, planId: planId, programId: programId, day: day, title: title,
                         status: .planned, movedFrom: nil, createdAt: now, updatedAt: now)
    }

    /// A move keeps the day the entry was first planned for: `movedFrom` is set on the first move
    /// and never overwritten. Moving revives a skipped row; moving a stored `done` is not offered
    /// by the surfaces (the store leaves the row untouched).
    /// Kotlin twin: `ScheduledPlan.moved`
    public static func moved(_ s: ScheduledSession, toDay day: String, now: Int) -> ScheduledSession {
        var next = s
        next.day = day
        next.status = .moved
        next.movedFrom = s.movedFrom ?? s.day
        next.updatedAt = now
        return next
    }

    /// Kotlin twin: `ScheduledPlan.skipped`
    public static func skipped(_ s: ScheduledSession, now: Int) -> ScheduledSession {
        var next = s
        next.status = .skipped
        next.updatedAt = now
        return next
    }

    /// The wearer's explicit claim — done even when no workout was recorded.
    /// Kotlin twin: `ScheduledPlan.completed`
    public static func completed(_ s: ScheduledSession, now: Int) -> ScheduledSession {
        var next = s
        next.status = .done
        next.updatedAt = now
        return next
    }

    /// A skipped entry put back on the plan for its current day: fresh `planned`, `movedFrom`
    /// cleared — the wearer recommits to the day it now sits on.
    /// Kotlin twin: `ScheduledPlan.resumed`
    public static func resumed(_ s: ScheduledSession, now: Int) -> ScheduledSession {
        var next = s
        next.status = .planned
        next.movedFrom = nil
        next.updatedAt = now
        return next
    }

    /// The reconcile rule: an open session counts done when a recorded workout shares its local
    /// day, and one workout completes at most one session — claimed by the earliest-created open
    /// row on that day (tie-break id), matching the fork's consume-once order. Callers pass the
    /// workout day keys already resolved (`dayKey(startTs, zoneId)` per retained row) and today's
    /// key, so the rule itself is timezone-free.
    /// Kotlin twin: `ScheduledPlan.reconcile`
    public static func reconcile(_ sessions: [ScheduledSession], workoutDayKeys: [String],
                                 today: String) -> [ResolvedScheduled] {
        var available = workoutDayKeys.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        let ordered = sessions.sorted {
            if $0.day != $1.day { return $0.day < $1.day }
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            return $0.id < $1.id
        }
        var claimed: Set<String> = []
        for session in ordered where session.status.isOpen {
            if (available[session.day] ?? 0) > 0 {
                available[session.day]! -= 1
                claimed.insert(session.id)
            }
        }
        return sessions.map { session in
            let effective: ScheduledSession.Status =
                session.status.isOpen && claimed.contains(session.id) ? .done : session.status
            return ResolvedScheduled(session: session, effectiveStatus: effective,
                                     isOverdue: session.status.isOpen && !claimed.contains(session.id)
                                        && session.day < today)
        }
    }

    /// "N of M done" per plan — keyed by planId; ad-hoc rows (nil) are not attributed to any plan.
    /// Counts use effective statuses, so the reconcile must run first.
    /// Kotlin twin: `ScheduledPlan.planSummary`
    public static func planSummary(_ resolved: [ResolvedScheduled]) -> [String: PlanSummary] {
        var summaries: [String: PlanSummary] = [:]
        for entry in resolved {
            guard let planId = entry.session.planId else { continue }
            var summary = summaries[planId] ?? PlanSummary(total: 0, done: 0)
            summary.total += 1
            if entry.effectiveStatus == .done { summary.done += 1 }
            summaries[planId] = summary
        }
        return summaries
    }
}
