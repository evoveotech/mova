import XCTest
@testable import StrandAnalytics

/// Mirror of Android `GoalProgressTest.kt` — same instants, same `Europe/Berlin` zone, same
/// expected values. Kotlin is the reference implementation (Feature 008 shipped Android-first);
/// this file is what stops the Swift twin drifting. The partition asserts are the mirror that
/// keeps the counted-workout disclosure equal to `progress().observed` on every fixture.
final class GoalProgressTests: XCTestCase {

    private let zone = "Europe/Berlin"
    private lazy var week = Goals.goalWeek(at: ms("2026-03-26T14:00:00Z"), zoneId: zone)
    private lazy var start = week.startMs
    private lazy var end = week.endMs

    private func ms(_ iso: String) -> Int64 {
        Int64(ISO8601DateFormatter().date(from: iso)!.timeIntervalSince1970 * 1000)
    }

    private func sec(_ iso: String) -> Int64 { ms(iso) / 1000 }

    private func workout(startedMs: Int64, durationSec: Int64 = 1800) -> GoalWorkoutPoint {
        GoalWorkoutPoint(startTs: startedMs / 1000, endTs: startedMs / 1000 + durationSec)
    }

    private func span(started: Int64, ended: Int64?) -> GoalTrackingSpan {
        GoalTrackingSpan(startedAtMs: started, endedAtMs: ended)
    }

    private func target(effectiveAt: Int64, minimum: Int) -> GoalTargetPoint {
        GoalTargetPoint(effectiveAtMs: effectiveAt, minimum: minimum)
    }

    /// Kotlin `goal()`: one target at the week start (minimum 3), one open span from the start.
    private func goal() -> (targets: [GoalTargetPoint], spans: [GoalTrackingSpan]) {
        ([target(effectiveAt: start, minimum: 3)], [span(started: start, ended: nil)])
    }

    func testLocalWeekUsesCalendarMidnightAcrossDaylightSaving() {
        XCTAssertEqual(start, ms("2026-03-22T23:00:00Z"))
        XCTAssertEqual(end, ms("2026-03-29T22:00:00Z"))
        XCTAssertEqual(167, (end - start) / 3_600_000)
        XCTAssertEqual(week, Goals.goalWeek(at: end - 1, zoneId: zone))
        XCTAssertEqual(end, Goals.goalWeek(at: end, zoneId: zone).startMs)
    }

    func testCountedByStartAndOnlyWhenComplete() {
        // The post-dedup history (Kotlin runs these through WorkoutEditing.dedupCrossSource — the
        // overlapping health-connect copy is already collapsed out here, per the caller contract).
        let history = [
            workout(startedMs: start),                 // counts — whoop
            workout(startedMs: start + 3_600_000),     // counts — lifting-import
            workout(startedMs: start - 3_600_000),     // outside week — apple-health
            workout(startedMs: end - 5_000),           // in week, ends AFTER `end` — unfinished
            workout(startedMs: end),                   // begins at week end — outside week
            workout(startedMs: start + 7_200_000, durationSec: 0), // zero duration
        ]
        let (targets, spans) = goal()

        let atClose = Goals.goalProgress(targets: targets, spans: spans, week: week, nowMs: end, workouts: history)
        XCTAssertEqual(2, atClose.observed)
        XCTAssertEqual(.missed, atClose.result)

        let after = Goals.goalProgress(targets: targets, spans: spans, week: week,
                                 nowMs: end + 3_600_000, workouts: history)
        XCTAssertEqual(3, after.observed)
        XCTAssertEqual(.met, after.result)

        // Disclosure partition agrees with the count and names the reasons.
        let partition = Goals.goalWorkoutPartition(spans: spans, week: week, nowMs: end, workouts: history)
        XCTAssertEqual(partition.counted.count, atClose.observed)
        XCTAssertEqual(Set(partition.excluded.map(\.reason)),
                       [.outsideWeek, .zeroDuration, .unfinishedOrFuture])
        XCTAssertEqual(2, partition.excluded.filter { $0.reason == .outsideWeek }.count)
    }

    func testEmptyPeriodsAndPartialTrackingDoNotBecomeMisses() {
        let (targets, spans) = goal()
        XCTAssertEqual(.noRecords, Goals.goalProgress(targets: targets, spans: spans, week: week,
                                                nowMs: end, workouts: []).result)

        let recorded = [workout(startedMs: start + 7_200_000)]
        XCTAssertEqual(.open, Goals.goalProgress(targets: targets, spans: spans, week: week,
                                           nowMs: start + 10_800_000, workouts: recorded).result)

        let partialSpans = [
            span(started: start, ended: start + 3_600_000),
            span(started: start + 10_800_000, ended: nil),
        ]
        let eligible = recorded + [workout(startedMs: start + 14_400_000)]
        let closed = Goals.goalProgress(targets: targets, spans: partialSpans, week: week,
                                  nowMs: end, workouts: eligible)
        XCTAssertEqual(1, closed.observed)
        XCTAssertTrue(closed.partial)
        XCTAssertEqual(.partial, closed.result)
        XCTAssertEqual(.met, Goals.goalProgress(targets: [target(effectiveAt: start, minimum: 1)],
                                          spans: partialSpans, week: week,
                                          nowMs: end, workouts: eligible).result)

        let partition = Goals.goalWorkoutPartition(spans: partialSpans, week: week, nowMs: end,
                                             workouts: eligible)
        XCTAssertEqual(partition.counted.count, closed.observed)
        XCTAssertEqual([.outsideTracking], partition.excluded.map(\.reason))
    }

    func testNextWeekTargetDoesNotRewriteHistory() {
        let (targets, spans) = goal()
        let extended = targets + [target(effectiveAt: end, minimum: 5)]
        XCTAssertEqual(3, Goals.goalProgress(targets: extended, spans: spans, week: week,
                                       nowMs: end, workouts: []).minimum)
        XCTAssertEqual(5, Goals.goalProgress(targets: extended, spans: spans,
                                       week: Goals.goalWeek(at: end, zoneId: zone),
                                       nowMs: end + 1_000, workouts: []).minimum)
    }
}
