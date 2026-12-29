import XCTest
@testable import StrandAnalytics

/// The scheduled-session ledger's pure rules — same fixtures the Kotlin `ScheduledPlanTest`
/// pins against the standalone-compiled Swift oracle.
final class PlanScheduleTests: XCTestCase {

    private let zone = "Europe/Berlin"

    private func session(_ id: String, day: String, planId: String? = "p1",
                         status: ScheduledSession.Status = .planned,
                         movedFrom: String? = nil, createdAt: Int = 1000) -> ScheduledSession {
        ScheduledSession(id: id, planId: planId, programId: "prog-\(id)", day: day,
                         title: "Session \(id)", status: status, movedFrom: movedFrom,
                         createdAt: createdAt, updatedAt: createdAt)
    }

    // MARK: dayKey

    func testDayKeyResolvesInTheGivenZone() {
        // 2026-12-15 23:30 UTC is already Dec 16 in Berlin — the day the wearer SEES.
        let ts = 1_797_377_400 // 2026-12-15T23:30:00Z
        XCTAssertEqual("2026-12-16", Plans.dayKey(at: ts, zoneId: zone))
        XCTAssertEqual("2026-12-15", Plans.dayKey(at: ts, zoneId: "UTC"))
        // An unparseable zone falls back to UTC (tests only — the store writes real zones).
        XCTAssertEqual("2026-12-15", Plans.dayKey(at: ts, zoneId: "Nowhere/Ville"))
    }

    // MARK: transitions

    func testMoveKeepsTheFirstPlannedDay() {
        let first = Plans.moved(session("a", day: "2026-12-08"), toDay: "2026-12-09", now: 2000)
        XCTAssertEqual("2026-12-09", first.day)
        XCTAssertEqual(.moved, first.status)
        XCTAssertEqual("2026-12-08", first.movedFrom)
        XCTAssertEqual(2000, first.updatedAt)
        let second = Plans.moved(first, toDay: "2026-12-11", now: 3000)
        XCTAssertEqual("2026-12-11", second.day)
        XCTAssertEqual("2026-12-08", second.movedFrom, "second move must not overwrite movedFrom")
    }

    func testMoveRevivesASkippedRow() {
        let skipped = Plans.skipped(session("a", day: "2026-12-08"), now: 2000)
        XCTAssertEqual(.skipped, skipped.status)
        let revived = Plans.moved(skipped, toDay: "2026-12-12", now: 3000)
        XCTAssertEqual(.moved, revived.status)
        XCTAssertEqual("2026-12-08", revived.movedFrom)
    }

    func testResumeClearsMovedFromAndReopens() {
        let moved = Plans.moved(session("a", day: "2026-12-08"), toDay: "2026-12-09", now: 2000)
        let skipped = Plans.skipped(moved, now: 3000)
        let resumed = Plans.resumed(skipped, now: 4000)
        XCTAssertEqual(.planned, resumed.status)
        XCTAssertNil(resumed.movedFrom)
        XCTAssertEqual("2026-12-09", resumed.day, "resume recommits to the day it now sits on")
        XCTAssertEqual(4000, resumed.updatedAt)
    }

    // MARK: reconcile

    func testReconcileCompletesOnSameDayAndStaysOpenWithoutWorkout() {
        let rows = [session("a", day: "2026-12-16"), session("b", day: "2026-12-17")]
        let resolved = Plans.reconcile(rows, workoutDayKeys: ["2026-12-16"], today: "2026-12-17")
        XCTAssertEqual(.done, resolved[0].effectiveStatus)
        XCTAssertEqual(.planned, resolved[1].effectiveStatus)
        XCTAssertFalse(resolved[1].isOverdue, "still-open on a future day is not overdue")
    }

    func testReconcileConsumesOnceInCreatedOrder() {
        // Two open sessions one day, ONE workout — the earlier-created row claims it.
        let rows = [session("b", day: "2026-12-16", createdAt: 2000),
                    session("a", day: "2026-12-16", createdAt: 1000)]
        let resolved = Plans.reconcile(rows, workoutDayKeys: ["2026-12-16"], today: "2026-12-16")
        XCTAssertEqual(.done, resolved.first { $0.session.id == "a" }?.effectiveStatus)
        XCTAssertEqual(.planned, resolved.first { $0.session.id == "b" }?.effectiveStatus)
    }

    func testReconcileTwoSessionsTwoWorkoutsBothDone() {
        let rows = [session("a", day: "2026-12-16"), session("b", day: "2026-12-16", createdAt: 2000)]
        let resolved = Plans.reconcile(rows, workoutDayKeys: ["2026-12-16", "2026-12-16"],
                                       today: "2026-12-16")
        XCTAssertEqual([.done, .done], resolved.map(\.effectiveStatus))
    }

    func testReconcileSkippedNeverAutoCompletesAndStoredDoneStays() {
        let rows = [session("a", day: "2026-12-16", status: .skipped),
                    session("b", day: "2026-12-16", status: .done)]
        let resolved = Plans.reconcile(rows, workoutDayKeys: ["2026-12-16"], today: "2026-12-17")
        XCTAssertEqual(.skipped, resolved[0].effectiveStatus)
        XCTAssertEqual(.done, resolved[1].effectiveStatus)
    }

    func testReconcileOverdueIsPresentational() {
        let rows = [session("a", day: "2026-12-10"),      // open, past → overdue
                    session("b", day: "2026-12-17"),      // open, future → not
                    session("c", day: "2026-12-10", status: .skipped)] // terminal, past → not
        let resolved = Plans.reconcile(rows, workoutDayKeys: [], today: "2026-12-16")
        XCTAssertTrue(resolved[0].isOverdue)
        XCTAssertFalse(resolved[1].isOverdue)
        XCTAssertFalse(resolved[2].isOverdue)
        // Overdue never mutates the stored status.
        XCTAssertEqual(.planned, resolved[0].session.status)
    }

    // MARK: planSummary

    func testPlanSummaryCountsEffectiveDonePerPlan() {
        let rows = [session("a", day: "2026-12-15", planId: "p1"),
                    session("b", day: "2026-12-16", planId: "p1"),
                    session("c", day: "2026-12-18", planId: "p2"),
                    session("d", day: "2026-12-16", planId: nil)]
        let resolved = Plans.reconcile(rows, workoutDayKeys: ["2026-12-15", "2026-12-16",
                                                            "2026-12-18"],
                                       today: "2026-12-16")
        let summary = Plans.planSummary(resolved)
        XCTAssertEqual(PlanSummary(total: 2, done: 2), summary["p1"])
        XCTAssertEqual(PlanSummary(total: 1, done: 1), summary["p2"])
        XCTAssertEqual(2, summary.count, "ad-hoc rows are attributed to no plan")
    }
}
