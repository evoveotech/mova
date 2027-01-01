import XCTest
@testable import StrandImport

final class HealthWritebackTests: XCTestCase {

    private let start = 1_700_000_000
    private var end: Int { start + 8 * 3600 }

    private func intervals(_ json: String?) -> [HealthWriteback.StageInterval] {
        HealthWriteback.stageIntervals(stagesJSON: json, sessionStart: start, sessionEnd: end)
    }

    func testSegmentShapeParsesAndSorts() {
        let json = """
        [{"start": \(start + 3600), "end": \(start + 5400), "stage": "deep"},
         {"start": \(start), "end": \(start + 3600), "stage": "light"},
         {"start": \(start + 5400), "end": \(start + 7200), "stage": "rem"}]
        """
        let out = intervals(json)
        XCTAssertEqual(out, [
            .init(start: start, end: start + 3600, kind: .light),
            .init(start: start + 3600, end: start + 5400, kind: .deep),
            .init(start: start + 5400, end: start + 7200, kind: .rem),
        ])
    }

    func testWakeAndAwakeBothMapToAwake() {
        let json = """
        [{"start": \(start), "end": \(start + 60), "stage": "wake"},
         {"start": \(start + 60), "end": \(start + 120), "stage": "awake"}]
        """
        XCTAssertEqual(intervals(json).map(\.kind), [.awake, .awake])
    }

    func testSegmentsClampedToSessionBounds() {
        let json = """
        [{"start": \(start - 600), "end": \(start + 600), "stage": "light"},
         {"start": \(end - 600), "end": \(end + 600), "stage": "rem"}]
        """
        let out = intervals(json)
        XCTAssertEqual(out.first, .init(start: start, end: start + 600, kind: .light))
        XCTAssertEqual(out.last, .init(start: end - 600, end: end, kind: .rem))
    }

    func testZeroAndNegativeLengthSegmentsDropped() {
        let json = """
        [{"start": \(start), "end": \(start), "stage": "deep"},
         {"start": \(start + 100), "end": \(start + 50), "stage": "rem"},
         {"start": \(end + 100), "end": \(end + 200), "stage": "light"}]
        """
        XCTAssertEqual(intervals(json), [])
    }

    func testUnknownStageLabelDropped() {
        let json = """
        [{"start": \(start), "end": \(start + 60), "stage": "hyperdrive"},
         {"start": \(start + 60), "end": \(start + 120), "stage": "deep"}]
        """
        XCTAssertEqual(intervals(json).map(\.kind), [.deep])
    }

    func testAggregateMinuteShapesReturnEmpty() {
        // Dict shape (Android/demo seeds) and per-stage-minutes array carry no timing.
        XCTAssertEqual(intervals(#"{"deep": 90, "rem": 60, "light": 210}"#), [])
        XCTAssertEqual(intervals(#"[{"stage": "deep", "min": 90}, {"stage": "rem", "min": 60}]"#), [])
    }

    func testMixedSegmentAndAggregateBailsEntirely() {
        // One segment missing start/end means the shape is untrustworthy — no partial mix.
        let json = """
        [{"start": \(start), "end": \(start + 3600), "stage": "light"},
         {"stage": "deep", "min": 90}]
        """
        XCTAssertEqual(intervals(json), [])
    }

    func testNilGarbageAndInvertedSessionReturnEmpty() {
        XCTAssertEqual(intervals(nil), [])
        XCTAssertEqual(intervals("not json"), [])
        XCTAssertEqual(HealthWriteback.stageIntervals(stagesJSON: "[]",
                                                      sessionStart: end, sessionEnd: start), [])
    }

    func testDoubleTimestampsAccepted() {
        let json = """
        [{"start": \(start).0, "end": \(start + 60).5, "stage": "deep"}]
        """
        XCTAssertEqual(intervals(json), [.init(start: start, end: start + 60, kind: .deep)])
    }

    // MARK: - mergedSleepPlan (#364 night-stitch)
    //
    // One write-back entry per BRIDGED night: the caller (HealthKitBridge) groups fragments with
    // SleepStageTotals.bridgedNightGroups; this pure layer folds each group into one span + one
    // merged stage timeline with every inter-fragment seam as an explicit `wake`, keyed by the
    // earliest fragment's immutable startTs, carrying the COMPLETE per-fragment key set so a night
    // previously exported as two entries deletes both before the merged write.

    private func frag(_ start: Int, _ end: Int, stages: String? = nil,
                      eff: Int? = nil) -> HealthWriteback.SleepFragment {
        .init(startTs: start, effectiveStartTs: eff ?? start, endTs: end, stagesJSON: stages)
    }
    private func stagesJSON(_ segs: [(Int, Int, String)]) -> String {
        "[" + segs.map { "{\"start\":\($0.0),\"end\":\($0.1),\"stage\":\"\($0.2)\"}" }
            .joined(separator: ",") + "]"
    }

    func testMergedPlanFoldsTwoFragmentsWithWakeSeam() {
        let t = 1_767_312_000
        let a = frag(t, t + 7_200, stages: stagesJSON([(t, t + 7_200, "light")]))
        let b = frag(t + 7_200 + 960, t + 14_400,
                     stages: stagesJSON([(t + 7_200 + 960, t + 14_400, "deep")]))
        let plan = HealthWriteback.mergedSleepPlan(groups: [[a, b]])
        XCTAssertEqual(plan.count, 1)
        let e = plan[0]
        XCTAssertEqual(e.keyStartTs, t)
        XCTAssertEqual(e.spanStart, t)
        XCTAssertEqual(e.spanEnd, t + 14_400)
        XCTAssertEqual(e.allKeyStartTs, [t, t + 7_200 + 960])
        // The seam sits EXACTLY on [prev.end, next.effectiveStart] as .awake.
        XCTAssertEqual(e.intervals, [
            .init(start: t, end: t + 7_200, kind: .light),
            .init(start: t + 7_200, end: t + 7_200 + 960, kind: .awake),
            .init(start: t + 7_200 + 960, end: t + 14_400, kind: .deep),
        ])
    }

    func testMergedPlanSingleFragmentMatchesLegacyShape() {
        let t = 1_767_312_000
        let a = frag(t, t + 7_200,
                     stages: stagesJSON([(t, t + 3_600, "light"), (t + 3_600, t + 7_200, "rem")]))
        let e = HealthWriteback.mergedSleepPlan(groups: [[a]])[0]
        XCTAssertEqual(e.keyStartTs, t)
        XCTAssertEqual(e.spanStart, t)
        XCTAssertEqual(e.spanEnd, t + 7_200)
        XCTAssertEqual(e.allKeyStartTs, [t])
        XCTAssertEqual(e.intervals, HealthWriteback.stageIntervals(
            stagesJSON: a.stagesJSON, sessionStart: t, sessionEnd: t + 7_200))
    }

    func testMergedPlanUnstagedFragmentsDegradeToUnspecifiedPlusSeam() {
        let t = 1_767_312_000
        let a = frag(t, t + 7_200)                       // no stagesJSON → honest unspecified block
        let b = frag(t + 7_200 + 960, t + 14_400)
        let e = HealthWriteback.mergedSleepPlan(groups: [[a, b]])[0]
        XCTAssertEqual(e.intervals, [
            .init(start: t, end: t + 7_200, kind: .unspecified),
            .init(start: t + 7_200, end: t + 7_200 + 960, kind: .awake),
            .init(start: t + 7_200 + 960, end: t + 14_400, kind: .unspecified),
        ])
    }

    func testMergedPlanMixedStagedAndUnstagedFragments() {
        let t = 1_767_312_000
        let a = frag(t, t + 7_200, stages: stagesJSON([(t, t + 7_200, "light")]))
        let b = frag(t + 7_200 + 960, t + 14_400)        // second fragment carries no timing
        let e = HealthWriteback.mergedSleepPlan(groups: [[a, b]])[0]
        XCTAssertEqual(e.intervals, [
            .init(start: t, end: t + 7_200, kind: .light),
            .init(start: t + 7_200, end: t + 7_200 + 960, kind: .awake),
            .init(start: t + 7_200 + 960, end: t + 14_400, kind: .unspecified),
        ])
    }

    func testMergedPlanEditedOnsetMovesSpanButNotKey() {
        let t = 1_767_312_000
        let a = frag(t, t + 7_200, eff: t + 600)         // user moved bedtime 10 min later
        let e = HealthWriteback.mergedSleepPlan(groups: [[a]])[0]
        XCTAssertEqual(e.keyStartTs, t)                  // immutable key
        XCTAssertEqual(e.spanStart, t + 600)             // edited onset drives the span
        XCTAssertEqual(e.intervals, [.init(start: t + 600, end: t + 7_200, kind: .unspecified)])
    }

    func testMergedPlanSkipsDegenerateFragmentsAndEmptyGroups() {
        let t = 1_767_312_000
        let bad = frag(t, t)                             // zero-length → contributes no interval
        let good = frag(t + 600, t + 7_200)
        let plan = HealthWriteback.mergedSleepPlan(groups: [[], [bad, good]])
        XCTAssertEqual(plan.count, 1)
        XCTAssertEqual(plan[0].spanStart, t + 600)
        // The degenerate fragment still contributes its key to the delete set (its old export, if
        // any, must clear), but produces no interval.
        XCTAssertEqual(plan[0].allKeyStartTs, [t, t + 600])
        XCTAssertEqual(plan[0].intervals, [.init(start: t + 600, end: t + 7_200, kind: .unspecified)])
    }

    // MARK: - Apple Health external UUID keys (#1503)

    /// The key must NOT embed a device id — the active strap id is not durable and embedding it
    /// stranded every prior record in Apple Health as unreachable duplicates after a re-pair.
    func testVitalKeyHasNoDeviceIdSegment() {
        let key = HealthWriteback.appleHealthVitalKey(metricId: "restingHeartRate", day: "2026-08-27")
        XCTAssertEqual(key, "mova:restingHeartRate:2026-08-27")
        // The key must be STABLE — no strap id, no hash, nothing that changes on a re-pair.
        XCTAssertFalse(key.contains("my-whoop"),
                       "the vital key must not embed a device id (#1503)")
    }

    func testSleepKeyHasNoDeviceIdSegment() {
        let startTs = 1_700_000_000
        let key = HealthWriteback.appleHealthSleepKey(startTs: startTs)
        XCTAssertEqual(key, "mova:sleep:1700000000")
        XCTAssertFalse(key.contains("my-whoop"),
                       "the sleep key must not embed a device id (#1503)")
    }

    func testWorkoutKeyHasNoDeviceIdSegment() {
        let startTs = 1_700_000_000
        let key = HealthWriteback.appleHealthWorkoutKey(startTs: startTs)
        XCTAssertEqual(key, "mova:workout:1700000000")
        XCTAssertFalse(key.contains("my-whoop"),
                       "the workout key must not embed a device id (#1503)")
    }

    /// #2210: the orphan reconciliation recognises one of our workouts in Health by this prefix, on a
    /// record whose timestamp it does not know and therefore cannot rebuild a key for. If the prefix and
    /// the builder ever drift, that match silently stops finding anything and orphaned workouts come
    /// back, with nothing failing to say so. Pinned against a real key rather than against itself.
    func testWorkoutKeyPrefixMatchesTheKeysItIsUsedToRecognise() {
        XCTAssertTrue(HealthWriteback.appleHealthWorkoutKey(startTs: 1_700_000_000)
                        .hasPrefix(HealthWriteback.appleHealthWorkoutKeyPrefix))
        XCTAssertTrue(HealthWriteback.appleHealthWorkoutKey(startTs: 0)
                        .hasPrefix(HealthWriteback.appleHealthWorkoutKeyPrefix))
        XCTAssertEqual(HealthWriteback.appleHealthWorkoutKeyPrefix, "mova:workout:")
    }

    /// The prefix must NOT match a sleep or vitals key, or the reconciliation would treat those as
    /// workouts of ours and consider deleting them.
    func testWorkoutKeyPrefixDoesNotMatchOtherKinds() {
        XCTAssertFalse(HealthWriteback.appleHealthSleepKey(startTs: 1_700_000_000)
                        .hasPrefix(HealthWriteback.appleHealthWorkoutKeyPrefix))
        XCTAssertFalse(HealthWriteback.appleHealthVitalKey(metricId: "heartRateVariabilitySDNN", day: "2026-01-01")
                        .hasPrefix(HealthWriteback.appleHealthWorkoutKeyPrefix))
    }

    /// The key is deterministic: the same inputs always produce the same key, so the
    /// delete-then-write reconciliation can find prior records across app restarts and strap
    /// lifecycle changes.
    func testKeysAreDeterministic() {
        XCTAssertEqual(
            HealthWriteback.appleHealthVitalKey(metricId: "heartRateVariabilitySDNN", day: "2026-01-01"),
            HealthWriteback.appleHealthVitalKey(metricId: "heartRateVariabilitySDNN", day: "2026-01-01"))
        XCTAssertEqual(
            HealthWriteback.appleHealthSleepKey(startTs: 123),
            HealthWriteback.appleHealthSleepKey(startTs: 123))
        XCTAssertEqual(
            HealthWriteback.appleHealthWorkoutKey(startTs: 456),
            HealthWriteback.appleHealthWorkoutKey(startTs: 456))
    }

    /// Different metrics on the same day produce different keys (no collision).
    func testVitalKeysDifferByMetric() {
        let day = "2026-08-27"
        let rhr = HealthWriteback.appleHealthVitalKey(metricId: "restingHeartRate", day: day)
        let hrv = HealthWriteback.appleHealthVitalKey(metricId: "heartRateVariabilitySDNN", day: day)
        let spo2 = HealthWriteback.appleHealthVitalKey(metricId: "oxygenSaturation", day: day)
        let resp = HealthWriteback.appleHealthVitalKey(metricId: "respiratoryRate", day: day)
        XCTAssertNotEqual(rhr, hrv)
        XCTAssertNotEqual(rhr, spo2)
        XCTAssertNotEqual(rhr, resp)
        XCTAssertNotEqual(hrv, spo2)
        XCTAssertNotEqual(hrv, resp)
        XCTAssertNotEqual(spo2, resp)
    }

    // MARK: - #1503 stranded-records sweep completion tracking (per-type, not a single boolean)

    /// An authorized type that has not been swept is pending — it should be attempted this run.
    func testStrandedSweepPendingForAuthorizedUnsweptType() {
        let pending = HealthWriteback.strandedSweepPending(
            swept: [], authorized: ["restingHeartRate", "sleepAnalysis"])
        XCTAssertEqual(pending, ["restingHeartRate", "sleepAnalysis"])
    }

    /// A type that was already swept is NOT pending again — the sweep is once per install per type.
    func testStrandedSweepSkipsAlreadySweptType() {
        let pending = HealthWriteback.strandedSweepPending(
            swept: ["restingHeartRate"], authorized: ["restingHeartRate", "sleepAnalysis"])
        XCTAssertEqual(pending, ["sleepAnalysis"])
    }

    /// A type the user DECLINED (absent from authorized) is never pending — it is not attempted and
    /// not marked swept, so a later grant still gets swept. This is the partial-authorization case.
    func testStrandedSweepNeverAttemptsDeclinedType() {
        let pending = HealthWriteback.strandedSweepPending(
            swept: [], authorized: ["restingHeartRate"])  // workouts declined
        XCTAssertFalse(pending.contains("workout"))
        XCTAssertEqual(pending, ["restingHeartRate"])
    }

    /// A type whose delete SUCCEEDED this run is added to the swept set, so it is not retried.
    func testStrandedSweepResultRecordsSuccessfulDelete() {
        let updated = HealthWriteback.strandedSweepResult(
            swept: ["restingHeartRate"], succeededThisRun: ["sleepAnalysis"])
        XCTAssertEqual(updated, ["restingHeartRate", "sleepAnalysis"])
    }

    /// A type whose delete FAILED (absent from succeededThisRun) is NOT added to the swept set, so
    /// it is retried on the next write-back run instead of being silently abandoned.
    func testStrandedSweepResultDoesNotRecordFailedDelete() {
        let updated = HealthWriteback.strandedSweepResult(
            swept: ["restingHeartRate"], succeededThisRun: [])  // sleep delete threw
        XCTAssertEqual(updated, ["restingHeartRate"])
        XCTAssertFalse(updated.contains("sleepAnalysis"))
    }

    /// The partial-authorization recovery sequence: run 1 sweeps only the authorized type; after a
    /// later grant, run 2 sweeps the newly-authorized type. The migration completes across runs.
    func testStrandedSweepCompletesAcrossRunsAfterLateAuthorizationGrant() {
        // Run 1: sleep granted, workouts declined. Only sleep is authorized.
        var swept: Set<String> = []
        let authRun1: Set<String> = ["sleepAnalysis"]
        let pending1 = HealthWriteback.strandedSweepPending(swept: swept, authorized: authRun1)
        XCTAssertEqual(pending1, ["sleepAnalysis"])
        // Sleep delete succeeds; workouts were never attempted (declined).
        swept = HealthWriteback.strandedSweepResult(swept: swept, succeededThisRun: ["sleepAnalysis"])
        XCTAssertEqual(swept, ["sleepAnalysis"])
        // Run 2: user later grants workouts.
        let authRun2: Set<String> = ["sleepAnalysis", "workout"]
        let pending2 = HealthWriteback.strandedSweepPending(swept: swept, authorized: authRun2)
        XCTAssertEqual(pending2, ["workout"], "the late-granted workout type must still be swept")
        // Workout delete succeeds; the migration is now complete.
        swept = HealthWriteback.strandedSweepResult(swept: swept, succeededThisRun: ["workout"])
        XCTAssertEqual(swept, ["sleepAnalysis", "workout"])
    }

    /// A delete that fails on run 1 is retried on run 2 and succeeds — the migration is not lost.
    func testStrandedSweepRetriesFailedDeleteOnNextRun() {
        var swept: Set<String> = []
        let auth: Set<String> = ["restingHeartRate", "sleepAnalysis"]
        // Run 1: sleep delete throws (absent from succeededThisRun).
        let pending1 = HealthWriteback.strandedSweepPending(swept: swept, authorized: auth)
        XCTAssertEqual(pending1, ["restingHeartRate", "sleepAnalysis"])
        swept = HealthWriteback.strandedSweepResult(swept: swept, succeededThisRun: ["restingHeartRate"])
        XCTAssertEqual(swept, ["restingHeartRate"])
        // Run 2: sleep is still pending (not marked swept), so it is retried and succeeds.
        let pending2 = HealthWriteback.strandedSweepPending(swept: swept, authorized: auth)
        XCTAssertEqual(pending2, ["sleepAnalysis"], "the failed sleep delete must be retried")
        swept = HealthWriteback.strandedSweepResult(swept: swept, succeededThisRun: ["sleepAnalysis"])
        XCTAssertEqual(swept, ["restingHeartRate", "sleepAnalysis"])
    }

    func testANightEndingAtTheNewestHeartRateIsStillOpen() {
        // Synced to 06:54 while the wearer slept on: the detected night ends at 06:53.
        XCTAssertTrue(HealthWriteback.nightIsStillOpen(endTs: 1_000, newestHeartRateTs: 1_060, now: 1_600))
    }

    func testANightWithHeartRateWellPastItsEndIsClosed() {
        XCTAssertFalse(HealthWriteback.nightIsStillOpen(endTs: 1_000, newestHeartRateTs: 1_000 + 20 * 60, now: 3_000))
    }

    func testANightIsWrittenAfterTheMaximumHoldEvenWithNoNewerHeartRate() {
        // Strap taken off to charge at wake: no newer heart rate arrives.
        XCTAssertTrue(HealthWriteback.nightIsStillOpen(endTs: 1_000, newestHeartRateTs: 1_000, now: 1_000 + 2 * 3_600 - 1))
        XCTAssertFalse(HealthWriteback.nightIsStillOpen(endTs: 1_000, newestHeartRateTs: 1_000, now: 1_000 + 2 * 3_600))
    }

    // MARK: - Incremental HR write-back
    //
    // `hrRewriteStart` decides the span the write-back deletes and re-saves. Getting it wrong in
    // either direction is expensive: too early and we pay the 48 h rewrite it exists to avoid;
    // too late (or nil when a change exists) and revised strap data never reaches Health.

    private func buckets(_ pairs: [(Int, Double)]) -> [HealthWriteback.WrittenBucket] {
        pairs.map { HealthWriteback.WrittenBucket(ts: $0.0, bpm: $0.1) }
    }

    /// First run after the scheme landed (no persisted map): rewrite the whole window, exactly
    /// what the pre-diff code did every time.
    func testHRRewriteStartWithNoMapRewritesTheWholeWindow() {
        let current = buckets([(1_000, 60), (1_060, 62)])
        XCTAssertEqual(HealthWriteback.hrRewriteStart(current: current, written: nil, windowStart: 1_000), 1_000)
    }

    /// The routine case the diff exists for: only the newest minutes are new — the rewrite opens
    /// at the first NEW bucket, not at the window start.
    func testHRRewriteStartOpensAtTheNewTail() {
        let written: [Int: Double] = [1_000: 60, 1_060: 62, 1_120: 61]
        let current = buckets([(1_000, 60), (1_060, 62), (1_120, 61), (1_180, 88), (1_240, 91)])
        XCTAssertEqual(HealthWriteback.hrRewriteStart(current: current, written: written, windowStart: 1_000), 1_180)
    }

    /// A window byte-identical to the last write costs no HealthKit traffic at all.
    func testHRRewriteStartSkipsAnUnchangedWindow() {
        let written: [Int: Double] = [1_000: 60, 1_060: 62]
        let current = buckets([(1_000, 60), (1_060, 62)])
        XCTAssertNil(HealthWriteback.hrRewriteStart(current: current, written: written, windowStart: 1_000))
    }

    /// A revision deep in the window opens the span THERE — the delete covers it and the save
    /// re-writes every bucket from that point forward, changed or not.
    func testHRRewriteStartOpensAtABackfilledRevision() {
        let written: [Int: Double] = [1_000: 60, 1_060: 62, 1_120: 61, 1_180: 70]
        let current = buckets([(1_000, 60), (1_060, 63), (1_120, 61), (1_180, 70)])
        XCTAssertEqual(HealthWriteback.hrRewriteStart(current: current, written: written, windowStart: 1_000), 1_060)
    }

    /// A bucket the store no longer returns (repair, re-baseline) leaves a stale Health sample:
    /// its ts counts as a change so the delete span covers it.
    func testHRRewriteStartCoversABucketThatVanishedFromTheStore() {
        let written: [Int: Double] = [1_000: 60, 1_060: 62, 1_120: 61]
        let current = buckets([(1_000, 60), (1_120, 61)])
        XCTAssertEqual(HealthWriteback.hrRewriteStart(current: current, written: written, windowStart: 1_000), 1_060)
    }

    /// Map entries BELOW the window start are outside the 48 h rewrite contract by design —
    /// they must not force a rewrite.
    func testHRRewriteStartIgnoresEntriesBelowTheWindow() {
        let written: [Int: Double] = [500: 99, 1_000: 60]
        let current = buckets([(1_000, 60)])
        XCTAssertNil(HealthWriteback.hrRewriteStart(current: current, written: written, windowStart: 1_000))
    }

    /// The merge that persists the map after a write-back: entries below the rewritten span are
    /// carried, entries inside it are replaced by what actually saved.
    func testMergeWrittenMapKeepsBelowSpanAndReplacesInside() {
        let unchanged: [Int: Double] = [900: 55, 1_000: 60, 1_060: 62]
        let saved = buckets([(1_000, 61), (1_120, 70)])
        let merged = HealthWriteback.mergeWrittenMap(unchanged: unchanged, saved: saved, below: 1_000)
        XCTAssertEqual(merged, [900: 55, 1_000: 61, 1_120: 70])
    }

    /// A mid-chunk failure persists only the chunks that committed: buckets that did not land are
    /// absent from the map, so the next run's diff treats them as missing — which they are, the
    /// delete already took them.
    func testMergeWrittenMapAfterPartialSave() {
        let unchanged: [Int: Double] = [1_000: 60, 1_060: 62, 1_120: 61]
        // Chunk 1 committed through 1_060; chunk 2 (1_120) threw.
        let saved = buckets([(1_000, 60), (1_060, 62)])
        let merged = HealthWriteback.mergeWrittenMap(unchanged: unchanged, saved: saved, below: 1_000)
        XCTAssertEqual(merged, [1_000: 60, 1_060: 62])
        // Next run diff: current still contains 1_120, written does not → change detected there.
        let current = buckets([(1_000, 60), (1_060, 62), (1_120, 61)])
        XCTAssertEqual(HealthWriteback.hrRewriteStart(current: current, written: merged, windowStart: 1_000), 1_120)
    }

    /// An empty prior map (first run after the scheme landed) merges to exactly what saved.
    func testMergeWrittenMapFromEmpty() {
        let merged = HealthWriteback.mergeWrittenMap(unchanged: [:],
                                                     saved: buckets([(1_000, 60), (1_060, 62)]), below: 1_000)
        XCTAssertEqual(merged, [1_000: 60, 1_060: 62])
    }

    // MARK: - 036/FR-03 write-plan signatures

    /// The signature is STABLE across calls (it persists across process boundaries, so it cannot
    /// use the process-randomised `hashValue`) and order-sensitive — callers pass plan parts in
    /// their build order.
    func testContentSignatureIsStableAndOrderSensitive() {
        let parts = ["HKQuantityTypeIdentifierRestingHeartRate|mova:…:2027-01-01|62.0|1700000000",
                     "retract|HKQuantityTypeIdentifierHeartRateVariabilitySDNN|mova:…:2027-01-02"]
        XCTAssertEqual(HealthWriteback.contentSignature(parts), HealthWriteback.contentSignature(parts))
        XCTAssertEqual(HealthWriteback.contentSignature(parts).count, 16)
        XCTAssertNotEqual(HealthWriteback.contentSignature(parts),
                          HealthWriteback.contentSignature(parts.reversed()))
    }

    /// Any plan difference must change the signature — a skipped run whose plan differs would leave
    /// stale records in Health permanently.
    func testContentSignatureMovesOnAnyPlanPartChange() {
        let base = HealthWriteback.contentSignature(["a|b|1.0|100"])
        for variant in [["a|b|2.0|100"], ["a|b|1.0|101"], ["a|b|1.0|100", "extra"], []] {
            XCTAssertNotEqual(base, HealthWriteback.contentSignature(variant), "\(variant)")
        }
    }

    /// Part boundaries must not collide: "ab"+"c" differs from "a"+"bc".
    func testContentSignatureSeparatesParts() {
        XCTAssertNotEqual(HealthWriteback.contentSignature(["ab", "c"]),
                          HealthWriteback.contentSignature(["a", "bc"]))
    }
}
