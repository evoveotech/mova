import XCTest
@testable import Strand

/// The Personal Experiment baseline is the explicit-NO control set, not "every day that isn't a Yes":
/// a day the user never answered belongs to no comparison — padding the baseline with it could reach
/// STRONGER SIGNAL with zero explicit No days and disagree with Behaviour Effects on the same screen.
/// Twin of the Kotlin `ExperimentBaselineTest`: same vectors, same expected lists.
final class ExperimentBaselineTests: XCTestCase {

    func testNeverAnsweredDaysAreNotControls() {
        let outcomeDays: Set<String> = ["2026-05-01", "2026-05-02", "2026-05-03", "2026-05-04"]
        let controlDays: Set<String> = ["2026-05-01", "2026-05-03"]
        XCTAssertEqual(
            ["2026-05-01", "2026-05-03"],
            experimentBaselineKeys(outcomeDays: outcomeDays, controlDays: controlDays,
                                   startedDay: "2026-06-01", span: 14))
    }

    func testYesDaysAndOnOrAfterStartDaysStayOut() {
        let outcomeDays: Set<String> = ["2026-05-30", "2026-05-31", "2026-06-01", "2026-06-02"]
        // Explicit NOs: the 30th counts; a No on/after the start is never baseline.
        let controlDays: Set<String> = ["2026-05-30", "2026-06-01", "2026-06-02"]
        XCTAssertEqual(
            ["2026-05-30"],
            experimentBaselineKeys(outcomeDays: outcomeDays, controlDays: controlDays,
                                   startedDay: "2026-06-01", span: 14))
    }

    func testSpanKeepsTheNewestBaselineDays() {
        let outcomeDays = Set((1...10).map { String(format: "2026-05-%02d", $0) })
        XCTAssertEqual(
            ["2026-05-08", "2026-05-09", "2026-05-10"],
            experimentBaselineKeys(outcomeDays: outcomeDays, controlDays: outcomeDays,
                                   startedDay: "2026-06-01", span: 3))
    }

    func testNoControlDaysMeansNoBaseline() {
        let outcomeDays: Set<String> = ["2026-05-01", "2026-05-02"]
        XCTAssertEqual(
            [],
            experimentBaselineKeys(outcomeDays: outcomeDays, controlDays: [],
                                   startedDay: "2026-06-01", span: 14))
        // The span clamps to at least one — but only over real explicit-No days.
        XCTAssertEqual(
            [],
            experimentBaselineKeys(outcomeDays: outcomeDays, controlDays: [],
                                   startedDay: "2026-06-01", span: 0))
    }
}
