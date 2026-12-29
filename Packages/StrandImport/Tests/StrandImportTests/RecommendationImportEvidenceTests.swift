import XCTest
@testable import StrandImport
import StrandAnalytics

/// Mirrors `RecommendationImportEvidenceTest` (spec 019's oracle, ported for
/// spec 029). Instants: `2026-12-10 22:40:00 +01:00` = `2026-12-10T21:40:00Z`
/// = 1796938800; `2026-12-11 06:30:00 +01:00` = `2026-12-11T05:30:00Z` = 1796967000.
final class RecommendationImportEvidenceTests: XCTestCase {
    private let cycleHeader =
        "Cycle start time,Cycle timezone,Wake onset,Asleep duration (min),Sleep need (min),Heart rate variability (ms),Resting heart rate (bpm)"
    private let cycle = "2026-12-10 22:30:00,+01:00,2026-12-11 06:30:00,420,480,45,58"
    private let sleepHeader = "Cycle start time,Cycle timezone,Sleep onset,Wake onset,Nap,Asleep duration (min)"
    private let sleep = "2026-12-10 22:30:00,+01:00,2026-12-10 22:40:00,2026-12-11 06:30:00,false,420"

    private func join(sleepRows: String? = nil, cycleRows: String? = nil)
        -> [DailyRecommendations.Night] {
        recommendationNights(
            cycles: CSVTable(text: cycleHeader + "\n" + (cycleRows ?? cycle)),
            sleeps: CSVTable(text: sleepHeader + "\n" + (sleepRows ?? sleep)),
            sourceId: "my-whoop")
    }

    func testMatchingRawCycleKeepsBothSourceTimesAndAllEvidence() throws {
        let night = try XCTUnwrap(join().single)
        XCTAssertEqual(night.wakeDay, "2026-12-11")
        XCTAssertEqual(night.startedAt, 1_796_938_800)
        XCTAssertEqual(night.endedAt, 1_796_967_000)
        XCTAssertEqual(night.asleepMinutes, 420)
        XCTAssertEqual(night.needMinutes, 480)
        XCTAssertEqual(night.hrv, 45)
        XCTAssertEqual(night.restingHr, 58)
    }

    func testSameDateDoesNotReplaceCycleIdentityAndNapsDoNotQualify() {
        XCTAssertTrue(join(sleepRows: sleep.replacingOccurrences(of: "06:30:00", with: "06:31:00")).isEmpty)
        XCTAssertTrue(join(sleepRows: sleep.replacingOccurrences(of: "false", with: "true")).isEmpty)
        XCTAssertTrue(join(sleepRows: sleep.replacingOccurrences(of: "false", with: "")).isEmpty)
    }

    func testConflictsAreRejectedAndIdenticalDuplicatesAreStable() {
        XCTAssertEqual(join(), join(sleepRows: sleep + "\n" + sleep,
                                    cycleRows: cycle + "\n" + cycle))
        XCTAssertTrue(join(sleepRows: sleep + "\n"
            + sleep.replacingOccurrences(of: ",420", with: ",409")).isEmpty)
        XCTAssertTrue(join(cycleRows: cycle + "\n"
            + cycle.replacingOccurrences(of: ",480", with: ",450")).isEmpty)
        let night = join(sleepRows: sleep.replacingOccurrences(of: ",420", with: ",409")).single
        XCTAssertNotNil(night)
        XCTAssertNil(night?.asleepMinutes)
    }

    func testDateOnlyAndAmbiguousOffsetsDoNotBecomeObservations() {
        XCTAssertTrue(join(sleepRows: sleep
            .replacingOccurrences(of: "2026-12-11 06:30:00", with: "2026-12-11")).isEmpty)
        XCTAssertTrue(join(sleepRows: sleep
            .replacingOccurrences(of: "+01:00", with: "unverified")).isEmpty)
        XCTAssertTrue(join(sleepRows: sleep
            .replacingOccurrences(of: "+01:00", with: "")).isEmpty)
    }

    func testDistinctCyclesWithOtherwiseIdenticalEvidenceStillConflict() {
        let alternateCycle = cycle.replacingOccurrences(of: "22:30:00", with: "22:34:00")
        let alternateSleep = sleep.replacingOccurrences(of: "22:30:00", with: "22:34:00")
        XCTAssertTrue(join(sleepRows: sleep + "\n" + alternateSleep,
                           cycleRows: cycle + "\n" + alternateCycle).isEmpty)
    }
}

private extension Array {
    /// The only element, or nil — Kotlin `single()` (throws >1; tests assume ≤1).
    var single: Element? { count == 1 ? self[0] : nil }
}
