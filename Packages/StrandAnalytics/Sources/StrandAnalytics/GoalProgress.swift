import Foundation

// MARK: - Goal progress — Swift twin of Android `com.mova.data.GoalProgress`
//
// Kotlin is the reference implementation: Feature 008's weekly workout-goal semantics shipped
// Android-first, so every decision here mirrors `GoalProgress.kt` line for line — Monday-aligned
// weeks in the GOAL's stored zone (not the device's current zone), the eligibility predicate order,
// and the result taxonomy. `GoalProgressTests` replays `GoalProgressTest.kt`'s fixtures verbatim;
// a Kotlin-side test asserts the new disclosure partition agrees with `progress().observed`, the
// mirror that stops the legibility count drifting from the result count.
//
// Units: goal/bookkeeping timestamps are epoch MILLISECONDS (matching the Android tables);
// workout startTs/endTs are epoch SECONDS (matching `WorkoutRow`).

/// One target entry: `minimum` applies from `effectiveAtMs` (epoch ms) forward. The latest target
/// at or before a week's start wins — an edit writes its row at the NEXT Monday and never rewrites
/// the week already running.
public struct GoalTargetPoint: Equatable, Sendable {
    public let effectiveAtMs: Int64
    public let minimum: Int

    public init(effectiveAtMs: Int64, minimum: Int) {
        self.effectiveAtMs = effectiveAtMs
        self.minimum = minimum
    }
}

/// One tracking span: the goal counted workouts between `startedAtMs` and `endedAtMs`
/// (epoch ms; `nil` ended = still tracking). Paused periods are gaps BETWEEN spans.
public struct GoalTrackingSpan: Equatable, Sendable {
    public let startedAtMs: Int64
    public let endedAtMs: Int64?

    public init(startedAtMs: Int64, endedAtMs: Int64?) {
        self.startedAtMs = startedAtMs
        self.endedAtMs = endedAtMs
    }
}

/// The only workout fields progress consults — epoch seconds, matching `WorkoutRow.startTs/endTs`.
public struct GoalWorkoutPoint: Equatable, Sendable {
    public let startTs: Int64
    public let endTs: Int64

    public init(startTs: Int64, endTs: Int64) {
        self.startTs = startTs
        self.endTs = endTs
    }
}

/// A Monday-aligned goal week resolved to instants in the goal's zone. `endMs` is exclusive.
public struct GoalWeek: Equatable, Sendable {
    public let startMs: Int64
    public let endMs: Int64

    public init(startMs: Int64, endMs: Int64) {
        self.startMs = startMs
        self.endMs = endMs
    }
}

/// `GoalResult` — same declaration order as Kotlin: `Open, Partial, NoRecords, Met, Missed`.
public enum GoalResult: String, Equatable, Sendable {
    case open, partial, noRecords, met, missed
}

public struct GoalProgress: Equatable, Sendable {
    public let minimum: Int
    public let observed: Int
    public let result: GoalResult
    public let partial: Bool
    public let tracked: Bool
    public let open: Bool
}

/// Why a workout did not count — the legibility disclosure added on top of the Kotlin count. The
/// FIRST failing predicate names the reason, in the same order `goalProgress` applies them:
/// in-week → complete → not-in-the-future → inside a tracking span.
public enum GoalExclusion: String, Equatable, Sendable {
    case outsideWeek, zeroDuration, unfinishedOrFuture, outsideTracking
}

/// A workout that did not count for the week, with the first check it failed.
public struct GoalExcludedWorkout: Equatable, Sendable {
    public let workout: GoalWorkoutPoint
    public let reason: GoalExclusion

    public init(workout: GoalWorkoutPoint, reason: GoalExclusion) {
        self.workout = workout
        self.reason = reason
    }
}

public struct GoalWorkoutPartition: Equatable, Sendable {
    public let counted: [GoalWorkoutPoint]
    public let excluded: [GoalExcludedWorkout]

    public init(counted: [GoalWorkoutPoint], excluded: [GoalExcludedWorkout]) {
        self.counted = counted
        self.excluded = excluded
    }
}

/// Namespace for the goal-week pure functions — the Kotlin twin file `GoalProgress.kt` keeps them
/// top-level, which Swift spells as statics on a caseless enum (matching the store's API shape).
public enum Goals {

    /// `weekAt(now, zone)` — the Monday-aligned week containing `nowMs`, resolved in `zoneId`.
    /// Mirrors `previousOrSame(MONDAY)` + `plusWeeks(1)`: DST shifts land inside the instants, so a
    /// week crossing a clock change keeps its real length (the Berlin spring week is 167 h, pinned
    /// in the tests). An unparseable `zoneId` falls back to UTC — the store only ever writes real
    /// `TimeZone` identifiers. Kotlin twin: `GoalProgress.weekAt`.
    public static func goalWeek(at nowMs: Int64, zoneId: String) -> GoalWeek {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zoneId) ?? TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: TimeInterval(nowMs) / 1000)
        // previousOrSame(MONDAY): Calendar weekday is 1=Sun…7=Sat; Monday is 2.
        let daysBack = (calendar.component(.weekday, from: now) + 5) % 7
        let monday = calendar.date(byAdding: .day, value: -daysBack, to: calendar.startOfDay(for: now))!
        let nextMonday = calendar.date(byAdding: .day, value: 7, to: monday)!
        return GoalWeek(
            startMs: Int64(monday.timeIntervalSince1970 * 1000),
            endMs: Int64(nextMonday.timeIntervalSince1970 * 1000)
        )
    }

    /// `TrackedWorkoutGoal.progress(week, now, workouts)`. `workouts` is the retained history after
    /// source filtering and duplicate selection — the caller's responsibility on both platforms
    /// (`Repository.workoutRows` on Apple, `readSavedWorkoutHistory` + `dedupCrossSource` on Android).
    /// Kotlin twin: `TrackedWorkoutGoal.progress`.
    public static func goalProgress(
        targets: [GoalTargetPoint],
        spans: [GoalTrackingSpan],
        week: GoalWeek,
        nowMs: Int64,
        workouts: [GoalWorkoutPoint]
    ) -> GoalProgress {
        let start = week.startMs
        let end = week.endMs
        let cutoff = nowMs
        let open = cutoff < end
        let through = min(end, cutoff)
        // Kotlin: targets.filter { it.effectiveAt <= start }.maxBy { it.effectiveAt }.minimum — an empty
        // targets list would NPE there; every create writes a target, so the precondition mirrors it.
        let minimum = targets.filter { $0.effectiveAtMs <= start }
            .max { $0.effectiveAtMs < $1.effectiveAtMs }!.minimum
        let partial = !spans.contains { $0.startedAtMs <= start && ($0.endedAtMs ?? Int64.max) >= through }
        let tracked = spans.contains { $0.startedAtMs <= through && ($0.endedAtMs ?? Int64.max) > start }
        let nowSec = nowMs / 1000
        let observed = workouts.filter { workout in
            let began = workout.startTs * 1000
            return began >= start && began < end && workout.endTs > workout.startTs
                && workout.endTs <= nowSec
                && spans.contains { began >= $0.startedAtMs && began < ($0.endedAtMs ?? Int64.max) }
        }.count
        let result: GoalResult = observed == 0 ? .noRecords
            : open ? .open
            : observed >= minimum ? .met
            : partial ? .partial
            : .missed
        return GoalProgress(minimum: minimum, observed: observed, result: result,
                            partial: partial, tracked: tracked, open: open)
    }

    /// Splits `workouts` into the rows that counted for `week` and the rows that did not (with the
    /// reason). `partition.counted.count` must always equal `goalProgress(...).observed` — pinned by
    /// tests on both platforms.
    public static func goalWorkoutPartition(
        spans: [GoalTrackingSpan],
        week: GoalWeek,
        nowMs: Int64,
        workouts: [GoalWorkoutPoint]
    ) -> GoalWorkoutPartition {
        let nowSec = nowMs / 1000
        var counted: [GoalWorkoutPoint] = []
        var excluded: [GoalExcludedWorkout] = []
        for workout in workouts {
            let began = workout.startTs * 1000
            let reason: GoalExclusion?
            if began < week.startMs || began >= week.endMs {
                reason = .outsideWeek
            } else if workout.endTs <= workout.startTs {
                reason = .zeroDuration
            } else if workout.endTs > nowSec {
                reason = .unfinishedOrFuture
            } else if !spans.contains(where: { began >= $0.startedAtMs && began < ($0.endedAtMs ?? Int64.max) }) {
                reason = .outsideTracking
            } else {
                reason = nil
            }
            if let reason {
                excluded.append(GoalExcludedWorkout(workout: workout, reason: reason))
            } else {
                counted.append(workout)
            }
        }
        return GoalWorkoutPartition(counted: counted, excluded: excluded)
    }

}
