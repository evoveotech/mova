import XCTest
@testable import StrandAnalytics
import WhoopProtocol

final class StrainScorerTests: XCTestCase {

    /// Build n consecutive 1 Hz HR samples at a constant bpm.
    private func hr(_ bpm: Int, _ n: Int, start: Int = 0) -> [HRSample] {
        (0..<n).map { HRSample(ts: start + $0, bpm: bpm) }
    }

    func testTanakaAndDefaultMax() {
        XCTAssertEqual(StrainScorer.tanakaHRmax(age: 30), 187.0, accuracy: 1e-9)
        XCTAssertEqual(StrainScorer.defaultMaxHR(age: 30), 190)
    }

    func testTrimpToStrainCeilingMapsTo100() {
        // Edwards 24 h ceiling TRIMP = 7200 → Effort exactly 100.0 with D = 7201
        // (rescaled from the old 21.0; the curve/saturation point is unchanged).
        XCTAssertEqual(StrainScorer.trimpToStrain(7200), 100.0, accuracy: 1e-9)
    }

    // MARK: - boutStrainEstimate (imported-workout estimate)

    /// The Kotlin-side oracle (`BoutStrainEstimateOracleTest`) pins the COMPILED
    /// Swift twin's stdout; this test pins the same expectations on the shipped
    /// function itself, so drift in either direction is caught on its own side.
    func testBoutStrainEstimateOracleValues() {
        let cases: [(avg: Double, dur: Double, rhr: Double, want: Double)] = [
            (60, 300, 60, 0), (80, 3600, 60, 0), (120, 7200, 60, 0),
            (140, 300, 60, 27.0), (140, 1200, 60, 41.81), (140, 3600, 60, 53.99),
            (140, 7200, 60, 61.75), (160, 3600, 60, 58.53), (180, 3600, 60, 64.25),
            (195, 3600, 60, 64.25),     // above HRmax clamps into zone 5, same as 180
            (140, 3600, 45, 53.99), (140, 3600, 50, 53.99), (140, 3600, 70, 46.28),
        ]
        for c in cases {
            let got = StrainScorer.boutStrainEstimate(avgBpm: c.avg, durationS: c.dur, restingHR: c.rhr)
            XCTAssertEqual(got ?? -1, c.want, accuracy: 0.005,
                           "avg=\(c.avg) dur=\(c.dur) rhr=\(c.rhr)")
        }
    }

    func testBoutStrainEstimateRefusesDescribableInputs() {
        XCTAssertNil(StrainScorer.boutStrainEstimate(avgBpm: 140, durationS: 0, restingHR: 60))
        XCTAssertNil(StrainScorer.boutStrainEstimate(avgBpm: 0, durationS: 3600, restingHR: 60))
        XCTAssertNil(StrainScorer.boutStrainEstimate(avgBpm: 140, durationS: 3600,
                                                     maxHR: 55, restingHR: 60))
    }

    func testWhoopAxisValuesMapAcrossTheWholeEffortRange() {
        let cases: [(whoop: Double, effort: Double)] = [
            (0, 0),
            (1, 4.761904761904762),
            (3.5, 16.666666666666668),
            (7, 33.333333333333336),
            (10.5, 50),
            (12.5, 59.523809523809526),
            (14, 66.66666666666667),
            (17.5, 83.33333333333333),
            (20, 95.23809523809524),
            (21, 100),
        ]

        for sample in cases {
            XCTAssertEqual(
                StrainScorer.effortValue(fromWhoopStrain: sample.whoop), sample.effort,
                accuracy: 0.0, "WHOOP \(sample.whoop) must map proportionally onto 0–100"
            )
        }
    }

    func testTrimpToStrainKnownValues() {
        XCTAssertEqual(StrainScorer.trimpToStrain(0), 0.0, accuracy: 1e-9)
        XCTAssertEqual(StrainScorer.trimpToStrain(-5), 0.0, accuracy: 1e-9)
        // 10.91 × 100/21 on the rescaled axis.
        XCTAssertEqual(StrainScorer.trimpToStrain(100), 51.96, accuracy: 1e-2)
    }

    func testStrainGoldenEdwardsZone5() {
        // 600 z5 samples at 1 Hz, resting 60, max 190. TRIMP = 600*5*(1/60)=50.
        // Effort = 100*ln(51)/ln(7201) = 44.27 (was 9.3 on the 0–21 axis).
        let s = StrainScorer.strain(hr(185, 600), maxHR: 190, restingHR: 60)
        XCTAssertEqual(s!, 44.27, accuracy: 1e-2)
    }

    /// #137 (partial-day sanity, PR #236 review): an imported ride is a short HR ISLAND — a 1–2 h
    /// window, not a full day of HR. Prove the day Effort from that island is SENSIBLE: it equals the
    /// Effort the same ride would score if worn on a strap for a full day. Edwards TRIMP integrates only
    /// over the samples present, and resting HR (≤ restingHR → zone weight 0) adds zero TRIMP, so a
    /// strap-less imported ride is neither diluted by the empty hours nor inflated by them — the number
    /// the user sees is the ride's own honest cardiovascular load, identical to a worn strap.
    func testImportedRidePartialDayEffortMatchesWornStrap() {
        // A 90-minute ride @ 150 bpm (moderate), mid-morning, sampled at 1 Hz.
        let ride = hr(150, 90 * 60, start: 8 * 3_600)

        // Import case (strap-less day): the ride is the ONLY HR on the day.
        let importEffort = StrainScorer.strain(ride, maxHR: 190, restingHR: 60)

        // Worn-strap case: the SAME ride embedded in a full 24 h of resting HR (60 bpm) around it.
        let restBefore = hr(60, 8 * 3_600, start: 0)
        let restAfter  = hr(60, 24 * 3_600 - 8 * 3_600 - 90 * 60, start: 8 * 3_600 + 90 * 60)
        let wornEffort = StrainScorer.strain(restBefore + ride + restAfter, maxHR: 190, restingHR: 60)

        XCTAssertNotNil(importEffort, "a 90-min HR island clears the minReadings/minSpan gates")
        // Identical: resting time contributes zero TRIMP, so the island scores the same either way.
        XCTAssertEqual(importEffort!, wornEffort!, accuracy: 1e-9,
                       "imported-ride Effort must equal the same ride worn on a strap")
        // A sensible MODERATE Effort for a 90-min zone-3 ride — not 0 (dark), not saturated (~100).
        XCTAssertGreaterThan(importEffort!, 20)
        XCTAssertLessThan(importEffort!, 90)
    }

    func testStrainReturnsNilTooFewReadings() {
        XCTAssertNil(StrainScorer.strain(hr(150, 599), maxHR: 190, restingHR: 60))
    }

    func testStrainReturnsNilInvalidHRR() {
        XCTAssertNil(StrainScorer.strain(hr(150, 600), maxHR: 60, restingHR: 60))
        XCTAssertNil(StrainScorer.strain(hr(150, 600), maxHR: 50, restingHR: 60))
    }

    func testStrainMonotonicInZoneTime() {
        // More time at high intensity → higher strain. Compare 600 vs 1200 z5 samples.
        let short = StrainScorer.strain(hr(185, 600), maxHR: 190, restingHR: 60)!
        let long = StrainScorer.strain(hr(185, 1200), maxHR: 190, restingHR: 60)!
        XCTAssertGreaterThan(long, short)
    }

    func testStrainMonotonicInIntensity() {
        // Same duration, higher zone → higher strain.
        let z3 = StrainScorer.strain(hr(155, 600), maxHR: 190, restingHR: 60)!  // ~73% HRR → w3
        let z5 = StrainScorer.strain(hr(185, 600), maxHR: 190, restingHR: 60)!  // ~96% HRR → w5
        XCTAssertGreaterThan(z5, z3)
    }

    func testStrainBanisterAlsoBounded() {
        let s = StrainScorer.strain(hr(185, 600), maxHR: 190, restingHR: 60, method: .banister)!
        XCTAssertGreaterThan(s, 0)
        XCTAssertLessThanOrEqual(s, 100.0)
    }

    // MARK: - #482/#480 sparse-strap acceptance + honest-zero (regression guards)

    /// Build n samples at a fixed cadence (default 30 s — the WHOOP 5/MG live-HR rate).
    private func hrEvery(_ bpm: Int, _ n: Int, stepS: Int = 30, start: Int = 0) -> [HRSample] {
        (0..<n).map { HRSample(ts: start + $0 * stepS, bpm: bpm) }
    }

    func testSparseStreamScoresOnceItSpansEnoughTime() {
        // The 5/MG case: only ~30 live samples at 30 s cadence — far under minReadings (600), but
        // they SPAN ~15 min, so the score should compute rather than return nil (which made the live
        // gauge fall back to a stale prior-day value). HR 185 is z5, so it produces a real number.
        let sparse = hrEvery(185, 30)                                // 30 × 30 s = 870 s span
        XCTAssertGreaterThanOrEqual(sparse.last!.ts - sparse.first!.ts, StrainScorer.minSpanSeconds)
        XCTAssertNotNil(StrainScorer.strain(sparse, maxHR: 190, restingHR: 60))
    }

    func testSparseStreamStillNilUnderSampleFloor() {
        // A handful of readings (under minSparseReadings) is too little to trust even if spread out.
        let tooFew = hrEvery(185, 5, stepS: 200)                     // 5 samples, wide span, < floor
        XCTAssertNil(StrainScorer.strain(tooFew, maxHR: 190, restingHR: 60))
    }

    func testLightDayHonestlyScoresZeroNotFabricated() {
        // #482: HR that never crosses ~50% HRR earns ZERO Effort, by design. With max 184 / rest 60,
        // zone 1 starts at 122 bpm; a day spent at 82–110 stays below it. The fix must NOT invent
        // load to make the gauge "look alive" — both a dense (4.0) and a sparse (5/MG) light day = 0.
        let denseLight = hr(105, 1200, start: 0)                     // 4.0-style, 20 min at 1 Hz
        let sparseLight = hrEvery(105, 40)                           // 5/MG-style, 40 × 30 s
        XCTAssertEqual(StrainScorer.strain(denseLight, maxHR: 184, restingHR: 60), 0.0)
        XCTAssertEqual(StrainScorer.strain(sparseLight, maxHR: 184, restingHR: 60), 0.0)
    }

    func testSparseStreamScoresRealWorkout() {
        // The same sparse cadence, but a genuine workout (z5) — Effort must be clearly > 0, proving the
        // zero above is about intensity, not about the sparse path swallowing real load.
        let sparseHard = hrEvery(175, 40)                            // 175 bpm ≈ 93% HRR → z5
        let s = StrainScorer.strain(sparseHard, maxHR: 184, restingHR: 60)
        XCTAssertNotNil(s)
        XCTAssertGreaterThan(s!, 0)
    }

    func testEstimateHRmaxObservedVsTanaka() {
        // Thin history but known age → tanaka.
        let (v1, src1) = StrainScorer.estimateHRmax([150, 160, 170], age: 30)
        XCTAssertEqual(v1, 187.0, accuracy: 1e-9)
        XCTAssertEqual(src1, "tanaka")

        // No age, no history → unknown.
        let (v2, src2) = StrainScorer.estimateHRmax([150], age: nil)
        XCTAssertEqual(v2, 0.0)
        XCTAssertEqual(src2, "unknown")

        // Dense history with a sustained high tail above tanaka → observed.
        // The 99.5th percentile must exceed 187, so the top ~0.5% must be high:
        // 700 samples, top 10 (>0.5%) at 195 → p99.5 lands in the high tail.
        var hist = Array(repeating: 120.0, count: 690)
        hist.append(contentsOf: Array(repeating: 195.0, count: 10))
        let (v3, src3) = StrainScorer.estimateHRmax(hist, age: 30)
        XCTAssertEqual(src3, "observed")
        XCTAssertGreaterThan(v3, 187.0)
    }

    func testPercentileLinearInterp() {
        XCTAssertEqual(StrainScorer.percentile([10, 20, 30, 40], 50), 25.0, accuracy: 1e-9)
        XCTAssertEqual(StrainScorer.percentile([10, 20, 30, 40], 0), 10.0, accuracy: 1e-9)
        XCTAssertEqual(StrainScorer.percentile([10, 20, 30, 40], 100), 40.0, accuracy: 1e-9)
    }

    func testFitStrainDenominator() throws {
        // Pairs generated from a known D should recover that D. Pairs use the rescaled
        // 0–100 axis (maxStrain = 100), matching fitStrainDenominator's maxStrain term.
        let knownD = 5000.0
        func strainFor(_ t: Double) -> Double { 100 * log(t + 1) / log(knownD) }
        let pairs = [(100.0, strainFor(100)), (1000.0, strainFor(1000)), (50.0, strainFor(50))]
        let fitted = try StrainScorer.fitStrainDenominator(pairs)
        XCTAssertEqual(fitted, knownD, accuracy: 1.0)
    }

    func testFitStrainDenominatorThrowsTooFew() {
        XCTAssertThrowsError(try StrainScorer.fitStrainDenominator([(100, 10)]))
    }

    // MARK: - Sparse-stream funnel (P5: watch-cadence HR -> day Effort)

    /// Apple Watch background HR lands a sample every few minutes — the cadence
    /// the Apple-Health/Health-Connect imports now persist into `hrSample`.
    /// This series is what a watch-only day looks like: n samples, gapS apart.
    private func sparse(_ bpm: Int, _ n: Int, gapS: Int = 300, start: Int = 0) -> [HRSample] {
        (0..<n).map { HRSample(ts: start + $0 * gapS, bpm: bpm) }
    }

    /// 30 samples at 5-min cadence spans 8,700 s — under the 600-sample dense
    /// floor but past the sparse gate (>=20 samples, >=600 s span), so a
    /// watch-only day DOES score rather than sitting nil.
    func testSparseWatchCadenceScoresThroughTheSparseGate() {
        let day = sparse(140, 30)
        let s = StrainScorer.strain(day, maxHR: 190, restingHR: 60)
        XCTAssertNotNil(s, "a watch-cadence day clears the sparse gate and gets an Effort")
        // Each sample is credited min(5, maxSampleGapMin) = 2 min -> 30 x 2 = 60
        // credited minutes. 140 bpm at rhr 60 / max 190 is zone 2, so TRIMP is
        // 2 x 60 = 120 — the same constant-bout load the estimator maps to 53.99.
        XCTAssertEqual(s!, 53.99, accuracy: 0.5)
    }

    /// The same wall-clock span at strap density scores HIGHER — a sparse day is
    /// an honest under-read (only credited minutes count), never inflated to
    /// what the un-sampled hours might have held.
    func testSparseDayUnderreadsTheSameDenseWindow() {
        let sparseDay = sparse(140, 30)                    // 30 x 300 s
        let denseDay = hr(140, 8_700)                      // same span, 1 Hz
        let sparseScore = StrainScorer.strain(sparseDay, maxHR: 190, restingHR: 60)!
        let denseScore = StrainScorer.strain(denseDay, maxHR: 190, restingHR: 60)!
        XCTAssertGreaterThan(denseScore, sparseScore,
                             "credited time, not wall-clock, drives the score")
    }

    /// Below BOTH gates the day stays nil — a couple of HR readings is never a
    /// fabricated Effort. Pinned on both refusal paths: too few samples
    /// regardless of span, and enough samples inside too short a span.
    func testBelowSparseGateStaysNil() {
        // 19 samples spanning 5,400 s: span qualifies, count does not.
        XCTAssertNil(StrainScorer.strain(sparse(140, 19), maxHR: 190, restingHR: 60))
        // 20 samples at 30 s spacing: 570 s of coverage, under minSpanSeconds.
        XCTAssertNil(StrainScorer.strain(sparse(140, 20, gapS: 30), maxHR: 190, restingHR: 60))
    }

    /// The honest core of sparse scoring: `maxSampleGapMin` caps what one sample
    /// can claim, so readings scattered across hours cannot invent a day of
    /// load. 21 max-zone samples spread over a full day credit 42 minutes of
    /// TRIMP, not 24 hours.
    func testSparseGapsNeverInventCreditedTime() {
        let scattered = sparse(185, 21, gapS: 3_600)       // one/hour at zone 5
        let durations = StrainScorer.sampleDurationsMinutes(scattered)
        XCTAssertEqual(durations.reduce(0, +), 42.0, accuracy: 1e-9,
                       "each sample caps at maxSampleGapMin no matter the real gap")
        // And the score that produces is the 42-minute zone-5 score — real, but
        // bounded by what was measured.
        let s = StrainScorer.strain(scattered, maxHR: 190, restingHR: 60)!
        let expected = StrainScorer.trimpToStrain(5.0 * 42.0)
        XCTAssertEqual(s, expected)
    }

    /// #983 — the resting HR a workout is scored with is not cosmetic; it moves every zone boundary.
    ///
    /// %HRR is `(bpm - resting) / (max - resting)`, so scoring someone whose real resting is 50 as if it
    /// were the hardcoded default of 60 shrinks the reserve AND raises the floor. At 136 bpm that is the
    /// difference between zone 1 and zone 2 — the same session, two Efforts. The saved-workout path
    /// used to fall back to the default while Today's Effort and the manual rescore threaded the measured
    /// value, so the SAVED workout disagreed with its own re-score.
    ///
    /// Twin: `StrainRestingHrTest.restingHrChangesTheZoneASampleLandsIn`.
    func testRestingHrChangesTheZoneASampleLandsIn() {
        XCTAssertEqual(StrainScorer.zoneWeight(136, restingHR: 60, hrReserve: 130), 1)
        XCTAssertEqual(StrainScorer.zoneWeight(136, restingHR: 50, hrReserve: 140), 2)
        // ...and that carries all the way through to the score, not just the zone.
        let window = hr(136, 1200)   // well past the >=600-sample gate this file pins above
        let asDefault = StrainScorer.strain(window, maxHR: 190, restingHR: 60)
        let asMeasured = StrainScorer.strain(window, maxHR: 190, restingHR: 50)
        XCTAssertNotNil(asDefault); XCTAssertNotNil(asMeasured)
        XCTAssertGreaterThan(asMeasured!, asDefault!,
                             "a lower measured resting puts the same HR in a higher zone, so Effort rises")
    }
}
