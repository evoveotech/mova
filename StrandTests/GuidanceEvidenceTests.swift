import XCTest
import WhoopStore
import StrandAnalytics
@testable import Strand

/// Spec 029 AC-05: `intactGuidanceNights` — a snapshot night survives only while the
/// stored session it claims is present, on the same device, unedited, with an
/// unadjusted onset and the same end. Mirror of the Kotlin `GuidanceEvidence` contract.
final class GuidanceEvidenceTests: XCTestCase {

    private func night(start: Int = 1_000, end: Int = 2_000,
                       source: String = "my-whoop") -> DailyRecommendations.Night {
        DailyRecommendations.Night(sourceId: source, wakeDay: "2026-12-11",
                                   startedAt: start, endedAt: end,
                                   asleepMinutes: 400, needMinutes: 480, hrv: 32, restingHr: 72)
    }

    private func session(_ n: DailyRecommendations.Night, userEdited: Bool = false,
                         startTsAdjusted: Int? = nil, deviceId: String? = nil,
                         endTs: Int? = nil) -> CachedSleepSession {
        CachedSleepSession(startTs: n.startedAt, endTs: endTs ?? n.endedAt,
                           efficiency: 90, restingHr: 50, avgHrv: 60, stagesJSON: "[]",
                           userEdited: userEdited, startTsAdjusted: startTsAdjusted,
                           deviceId: deviceId ?? n.sourceId)
    }

    func testIntactSessionKeepsNight() {
        let n = night()
        XCTAssertEqual([n], intactGuidanceNights([n], sessions: [session(n)]))
    }

    func testDeletedSessionDropsNight() {
        XCTAssertEqual([], intactGuidanceNights([night()], sessions: []))
    }

    func testEditedSessionDropsNight() {
        let n = night()
        XCTAssertEqual([], intactGuidanceNights([n], sessions: [session(n, userEdited: true)]))
    }

    func testAdjustedOnsetDropsNight() {
        let n = night()
        XCTAssertEqual([], intactGuidanceNights([n], sessions: [session(n, startTsAdjusted: 980)]))
    }

    func testOtherDeviceAttributionDropsNight() {
        let n = night()
        XCTAssertEqual([], intactGuidanceNights([n], sessions: [session(n, deviceId: "whoop-abc")]))
    }

    func testMovedEndDropsNight() {
        let n = night()
        XCTAssertEqual([], intactGuidanceNights([n], sessions: [session(n, endTs: 2_100)]))
    }

    func testMixedNightsFilterIndependently() {
        let keep = night()
        let drop = night(start: 5_000, end: 6_000)
        let intact = intactGuidanceNights([keep, drop],
                                          sessions: [session(keep),
                                                     session(drop, userEdited: true)])
        XCTAssertEqual([keep], intact)
    }
}
