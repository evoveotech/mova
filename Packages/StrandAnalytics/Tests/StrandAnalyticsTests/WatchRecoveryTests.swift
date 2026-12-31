import XCTest
@testable import StrandAnalytics

/// Tests for `WatchRecovery`, the honesty-critical recovery-from-daily-aggregate engine behind
/// "Apple Watch as a device". The watch gives sparse daily SDNN + resting HR rather than the
/// strap's dense RR stream, so these fixtures pin the BEHAVIOUR (at-baseline ≈ mid, high-HRV /
/// low-RHR → high, thin history → PROVISIONAL score at calibrating confidence via the population
/// prior, missing today → nil + calibrating) regardless of the exact logistic constants, which are
/// inherited unchanged from `RecoveryScorer` (the strap Charge engine) so watch recovery and strap
/// recovery sit on the same scale.
final class WatchRecoveryTests: XCTestCase {

    // A person whose HRV today equals their baseline and RHR equals baseline → mid recovery,
    // solid confidence (14 nights of history clears the trusted gate).
    func testAtBaselineGivesMidRecoverySolid() {
        let hist = Array(repeating: 45.0, count: 14)            // 14 nights of SDNN
        let rhrHist = Array(repeating: 52.0, count: 14)
        let out = WatchRecovery.compute(todaySDNN: 45.0, todayRHR: 52,
                                        sdnnHistory: hist, rhrHistory: rhrHist)
        XCTAssertNotNil(out.recovery)
        XCTAssertGreaterThanOrEqual(out.recovery!, 40)
        XCTAssertLessThanOrEqual(out.recovery!, 60)
        XCTAssertEqual(out.confidence, .solid)
    }

    // HRV well above baseline + RHR below baseline → high recovery.
    func testHighHRVLowRHRGivesHighRecovery() {
        let hist = Array(repeating: 45.0, count: 14)
        let rhrHist = Array(repeating: 52.0, count: 14)
        let out = WatchRecovery.compute(todaySDNN: 70.0, todayRHR: 46,
                                        sdnnHistory: hist, rhrHistory: rhrHist)
        XCTAssertNotNil(out.recovery)
        XCTAssertGreaterThan(out.recovery!, 65)
    }

    // HRV well below baseline + RHR above baseline → low recovery (the symmetric case;
    // a bad night must read low, not get floored at mid).
    func testLowHRVHighRHRGivesLowRecovery() {
        let hist = Array(repeating: 45.0, count: 14)
        let rhrHist = Array(repeating: 52.0, count: 14)
        let out = WatchRecovery.compute(todaySDNN: 22.0, todayRHR: 62,
                                        sdnnHistory: hist, rhrHistory: rhrHist)
        XCTAssertNotNil(out.recovery)
        XCTAssertLessThan(out.recovery!, 40)
    }

    // MARK: - Prior-anchored cold start

    // Two nights of history: below the seed gate the population prior anchors the baseline, so the
    // wearer gets a real provisional score — labelled calibrating, never a fabricated certainty and
    // never a misleading blank.
    func testThinHistoryScoresProvisionallyAtCalibrating() {
        let out = WatchRecovery.compute(todaySDNN: 45.0, todayRHR: 52,
                                        sdnnHistory: [45, 46], rhrHistory: [52, 51])
        XCTAssertNotNil(out.recovery)
        XCTAssertGreaterThanOrEqual(out.recovery!, 0)
        XCTAssertLessThanOrEqual(out.recovery!, 100)
        XCTAssertEqual(out.confidence, .calibrating)
    }

    // One SDNN night alone already scores: the prior carries the remaining weight.
    func testASingleNightScoresProvisionally() {
        let out = WatchRecovery.compute(todaySDNN: 45.0, todayRHR: 52,
                                        sdnnHistory: [45], rhrHistory: [52])
        XCTAssertNotNil(out.recovery)
        XCTAssertEqual(out.confidence, .calibrating)
    }

    // Four valid nights clear the seed gate: the personal baseline stands alone and the score is
    // real — but the watch lane's `minBaselineNights` (7) floor keeps the confidence calibrating,
    // since SDNN history is deliberately held to a higher bar than the strap's.
    func testFourValidNightsStayCalibratingUnderWatchFloor() {
        let out = WatchRecovery.compute(todaySDNN: 45.0, todayRHR: 52,
                                        sdnnHistory: [45, 46, 44, 45], rhrHistory: [52, 51, 52, 53])
        XCTAssertNotNil(out.recovery)
        XCTAssertEqual(out.confidence, .calibrating)
    }

    // Seven personal nights clear the watch floor: the score now reports past calibrating.
    func testSevenValidNightsLiftOffCalibrating() {
        let out = WatchRecovery.compute(todaySDNN: 45.0, todayRHR: 52,
                                        sdnnHistory: [45, 46, 44, 45, 45, 46, 44],
                                        rhrHistory: [52, 51, 52, 53, 52, 51, 52])
        XCTAssertNotNil(out.recovery)
        XCTAssertNotEqual(out.confidence, .calibrating)
        XCTAssertNotEqual(out.confidence, .solid, "seven nights is building, not trusted")
    }

    // MARK: - The seed gate counts ACCEPTED nights, not raw entries (issue #62)

    // Seven RAW history entries of which only four are physiologically valid clear the seed gate on
    // ACCEPTED nights: the rejected -1 / 0 / 999 readings can't buy a score early, the four real ones
    // fold a provisional personal baseline — still calibrating under the watch floor.
    func testSevenRawNightsWithFourValidScoreButStayCalibrating() {
        let out = WatchRecovery.compute(todaySDNN: 45.0, todayRHR: nil,
                                        sdnnHistory: [45, 46, 47, 48, -1, 0, 999], rhrHistory: [])
        XCTAssertNotNil(out.recovery)
        XCTAssertEqual(out.confidence, .calibrating)
    }

    // Seven raw entries of which only three are valid: still under the seed gate, so the prior
    // anchors — a provisional score at calibrating, not a blank.
    func testSevenRawNightsWithThreeValidScoresProvisionally() {
        let out = WatchRecovery.compute(todaySDNN: 45.0, todayRHR: nil,
                                        sdnnHistory: [45, 46, 47, -1, 0, 999, 1000], rhrHistory: [])
        XCTAssertNotNil(out.recovery)
        XCTAssertEqual(out.confidence, .calibrating)
    }

    // Missing today's HRV → calibrating, nil (we never score off RHR alone).
    func testMissingTodayCalibrates() {
        let out = WatchRecovery.compute(todaySDNN: nil, todayRHR: 52,
                                        sdnnHistory: Array(repeating: 45.0, count: 14),
                                        rhrHistory: Array(repeating: 52.0, count: 14))
        XCTAssertNil(out.recovery)
        XCTAssertEqual(out.confidence, .calibrating)
    }

    // Missing today's RHR (but HRV present + baseline usable) → still scores off HRV alone,
    // honestly, rather than nil-ing out. RHR is an optional term.
    func testMissingTodayRHRStillScoresFromHRV() {
        let hist = Array(repeating: 45.0, count: 14)
        let rhrHist = Array(repeating: 52.0, count: 14)
        let out = WatchRecovery.compute(todaySDNN: 45.0, todayRHR: nil,
                                        sdnnHistory: hist, rhrHistory: rhrHist)
        XCTAssertNotNil(out.recovery)
        // At-baseline HRV with the RHR term dropped should still land near the mid band.
        XCTAssertGreaterThanOrEqual(out.recovery!, 40)
        XCTAssertLessThanOrEqual(out.recovery!, 70)
    }

    // MARK: - The RHR term needs an honest RHR baseline (issue #61, reworked by the prior anchor)

    // An empty RHR history no longer folds the synthetic midpoint #1988 rejected — the population
    // prior anchors it, so today's reading scores against a real estimate (62 bpm centre). A 52 bpm
    // RHR is comfortably below the population centre and LIFTS the score above the HRV-only number —
    // the honest direction, and one the old fabricated-midpoint path could never produce.
    func testEmptyRHRHistoryScoresAgainstThePrior() {
        let hist = Array(repeating: 45.0, count: 7)
        let withRHR = WatchRecovery.compute(todaySDNN: 45.0, todayRHR: 52,
                                            sdnnHistory: hist, rhrHistory: [])
        let hrvOnly = WatchRecovery.compute(todaySDNN: 45.0, todayRHR: nil,
                                            sdnnHistory: hist, rhrHistory: [])
        XCTAssertNotNil(withRHR.recovery)
        XCTAssertNotNil(hrvOnly.recovery)
        XCTAssertGreaterThan(withRHR.recovery!, hrvOnly.recovery!,
                             "a below-prior RHR must lift the score, not sit neutrally")
        // The same literal the Kotlin twin pins, so the oracle guards BOTH directions: a Swift-side
        // drift would break here rather than silently diverging from Android.
        XCTAssertEqual(withRHR.recovery!, 70.83795324161494, accuracy: 1e-12)
    }

    // An RHR history that is entirely out of physiological range accepts no night at all — the same
    // prior-anchored state as an empty history, so the term contributes identically.
    func testUnusableRHRHistoryScoresLikeThePriorAnchoredEmptyCase() {
        let hist = Array(repeating: 45.0, count: 7)
        let junk = Array(repeating: 300.0, count: 7)   // above restingHRCfg.maxVal (120)
        let withJunk = WatchRecovery.compute(todaySDNN: 45.0, todayRHR: 52,
                                             sdnnHistory: hist, rhrHistory: junk)
        let withEmpty = WatchRecovery.compute(todaySDNN: 45.0, todayRHR: 52,
                                              sdnnHistory: hist, rhrHistory: [])
        XCTAssertNotNil(withJunk.recovery)
        XCTAssertEqual(withJunk.recovery!, withEmpty.recovery!, accuracy: 1e-12)
    }

    // Once the RHR baseline IS personal (≥ Baselines.minNightsSeed accepted nights) the prior drops
    // out entirely: a resting HR above baseline must pull the score below the HRV-only number.
    func testUsableRHRHistoryStillContributes() {
        let hist = Array(repeating: 45.0, count: 7)
        let rhrHist = Array(repeating: 52.0, count: 4)   // exactly the seed gate → provisional
        let withRHR = WatchRecovery.compute(todaySDNN: 45.0, todayRHR: 62,
                                            sdnnHistory: hist, rhrHistory: rhrHist)
        let hrvOnly = WatchRecovery.compute(todaySDNN: 45.0, todayRHR: nil,
                                            sdnnHistory: hist, rhrHistory: rhrHist)
        XCTAssertNotNil(withRHR.recovery)
        XCTAssertNotNil(hrvOnly.recovery)
        XCTAssertLessThan(withRHR.recovery!, hrvOnly.recovery! - 1.0)
    }

    // Watch recovery is on the SAME scale as strap recovery: feeding identical at-baseline inputs
    // to RecoveryScorer directly (HRV + RHR terms only) reproduces WatchRecovery's number.
    func testSameScaleAsStrapRecovery() {
        let hist = Array(repeating: 45.0, count: 14)
        let rhrHist = Array(repeating: 52.0, count: 14)
        let out = WatchRecovery.compute(todaySDNN: 58.0, todayRHR: 50,
                                        sdnnHistory: hist, rhrHistory: rhrHist)
        let hrvBase = Baselines.foldHistory(hist.map { Optional($0) }, cfg: Baselines.hrvCfg)
        let rhrBase = Baselines.foldHistory(rhrHist.map { Optional($0) }, cfg: Baselines.restingHRCfg)
        let strap = RecoveryScorer.recovery(hrv: 58.0, rhr: 50.0, resp: nil,
                                            hrvBaseline: hrvBase, rhrBaseline: rhrBase,
                                            respBaseline: nil, sleepPerf: nil)
        XCTAssertNotNil(out.recovery)
        XCTAssertNotNil(strap)
        XCTAssertEqual(out.recovery!, strap!, accuracy: 0.0001)
    }
}
