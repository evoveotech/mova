import XCTest
@testable import StrandAnalytics

/// Tests for the measurement-method machinery that replaced #459's `deviceEraEpoch`/`brandBucket`:
/// `Baselines.measurementMethodBucket` (source id → method tag) and `Baselines.applyPrior` (the
/// population-prior blend that anchors a baseline while its own-method history is below
/// `minNightsSeed`). Mirrors the Kotlin `MeasurementMethodTest` so both platforms bucket and blend
/// identically.
final class MeasurementMethodTests: XCTestCase {

    // MARK: - measurementMethodBucket

    /// Every WHOOP-origin id — the "my-whoop" seed, a registry "whoop-<id>", and the computed
    /// "my-whoop-mova" namespace — is the same RR sensor method and buckets together.
    func testWhoopIdsCollapseToOneMethod() {
        XCTAssertEqual(Baselines.measurementMethodBucket("my-whoop"), "whoop")
        XCTAssertEqual(Baselines.measurementMethodBucket("my-whoop-mova"), "whoop")
        XCTAssertEqual(Baselines.measurementMethodBucket("whoop-AA:BB:CC:DD:EE:FF"), "whoop")
        XCTAssertEqual(Baselines.measurementMethodBucket("whoop-EA:DC:0C:67:20:04-mova"), "whoop")
    }

    /// The watch/health-aggregator streams are their OWN methods — unlike #459's coarse brand bucket
    /// (which folded apple-health under "whoop"), a night measured by watch R-R is a different scale
    /// and folds separately.
    func testHealthAggregatorsAreDistinctMethods() {
        XCTAssertEqual(Baselines.measurementMethodBucket("apple-health"), "apple-health")
        XCTAssertEqual(Baselines.measurementMethodBucket("health-connect"), "health-connect")
    }

    func testOtherWearableBrandsAreDistinctMethods() {
        XCTAssertEqual(Baselines.measurementMethodBucket("oura-2H3B2405003655"), "oura")
        XCTAssertEqual(Baselines.measurementMethodBucket("oura-import"), "oura")
        XCTAssertEqual(Baselines.measurementMethodBucket("fitbit-import"), "fitbit")
        XCTAssertEqual(Baselines.measurementMethodBucket("garmin-import"), "garmin")
    }

    /// An unknown source conservatively keeps its own bucket: isolation can only under-share a
    /// baseline, never mix scales.
    func testUnknownIdsKeepTheirOwnBucket() {
        XCTAssertEqual(Baselines.measurementMethodBucket("polar-h10-xyz"), "other:polar-h10-xyz")
        XCTAssertEqual(Baselines.measurementMethodBucket("xiaomi-band-9"), "other:xiaomi-band-9")
    }

    // MARK: - applyPrior

    private let prior = Baselines.MetricPrior(mean: 40.0, spread: 16.0)
    private let hrvCfg = Baselines.hrvCfg

    /// n=0: the blended state is exactly the prior — a first-ever night's score is anchored on the
    /// population estimate, not the rejected synthetic config midpoint.
    func testEmptyHistoryBlendsToThePriorExactly() {
        let fold = Baselines.applyPrior(Baselines.foldHistory([], cfg: hrvCfg), prior: prior)
        XCTAssertTrue(fold.priorAnchored)
        XCTAssertTrue(fold.scoreable)
        XCTAssertFalse(fold.usable)
        XCTAssertEqual(fold.nValid, 0)
        XCTAssertEqual(fold.status, .calibrating, "the prior anchors the VALUE, never the evidence count")
        XCTAssertEqual(fold.baseline, 40.0, accuracy: 1e-9)
        XCTAssertEqual(fold.spread, 16.0, accuracy: 1e-9)
    }

    /// The blend supplies exactly the missing weight: (n·b + (seed−n)·μ₀)/seed, prior-only at n=0 and
    /// exactly the personal fold at n = minNightsSeed.
    func testTheBlendWeightsPersonalThenPrior() {
        let seed = Double(Baselines.minNightsSeed)
        for n in 1..<Baselines.minNightsSeed {
            let values = Array(repeating: 60.0, count: n).map(Optional.some)
            let personal = Baselines.foldHistory(values, cfg: hrvCfg)
            let blended = Baselines.applyPrior(Baselines.foldHistory(values, cfg: hrvCfg), prior: prior)
            let w = seed - Double(n)
            XCTAssertEqual(blended.baseline,
                           (Double(n) * personal.baseline + w * prior.mean) / seed,
                           accuracy: 1e-9, "n=\(n)")
            XCTAssertEqual(blended.spread,
                           (Double(n) * personal.spread + w * prior.spread) / seed,
                           accuracy: 1e-9, "n=\(n)")
            XCTAssertTrue(blended.priorAnchored)
        }
    }

    /// At and past the seed gate the prior adds NOTHING — an established baseline is byte-identical
    /// to the pre-prior fold.
    func testThePriorAddsNothingAtOrPastTheSeedGate() {
        for n in [Baselines.minNightsSeed, Baselines.minNightsSeed + 3, 21] {
            let values = (0..<n).map { Double(35 + $0 % 11) } .map(Optional.some)
            XCTAssertEqual(Baselines.foldHistory(values, cfg: hrvCfg),
                           Baselines.applyPrior(Baselines.foldHistory(values, cfg: hrvCfg), prior: prior),
                           "n=\(n) must fold identically with and without the prior")
        }
    }

    /// A nil prior is a no-op: `foldHistory` without it keeps the pre-prior contract exactly.
    func testNilPriorIsANoOp() {
        let values: [Double?] = [45, nil, 47]
        XCTAssertEqual(Baselines.foldHistory(values, cfg: hrvCfg),
                       Baselines.applyPrior(Baselines.foldHistory(values, cfg: hrvCfg), prior: nil))
        XCTAssertFalse(Baselines.applyPrior(Baselines.foldHistory(values, cfg: hrvCfg), prior: nil).priorAnchored)
    }

    /// Missing nights still count against the personal total but don't pull the blend: n is the
    /// VALID count, so nils hold the blend nearer the prior.
    func testMissingNightsDoNotAdvanceThePersonalWeight() {
        let blended = Baselines.applyPrior(Baselines.foldHistory([60, nil, nil], cfg: hrvCfg), prior: prior)
        XCTAssertEqual(blended.nValid, 1)
        XCTAssertEqual(blended.baseline, (60.0 + 3 * prior.mean) / 4.0, accuracy: 1e-9)
        XCTAssertTrue(blended.priorAnchored)
    }
}
