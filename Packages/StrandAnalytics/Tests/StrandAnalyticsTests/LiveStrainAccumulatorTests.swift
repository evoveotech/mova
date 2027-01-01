import XCTest
@testable import StrandAnalytics
import WhoopProtocol

/// spec 036 FR-16 — the incremental `LiveStrainAccumulator` must produce the same live strain the
/// batch `strain(_:)` fold produced: per-sample durations are the gap to the NEXT sample (clamped,
/// fallback on a zero gap) and the tail reuses the gap before it, so appending only rewrites the
/// previous tail's term. These fixtures pin that on a deliberately NON-uniform stream — 1 s live
/// gaps, 30 s banked cadence, a dropout wider than `maxSampleGapMin`, and a zero-gap duplicate —
/// the shapes a real workout feed actually emits.
///
/// Twin of Kotlin `LiveStrainAccumulatorTest` — same fixtures, same tolerances.
final class LiveStrainAccumulatorTests: XCTestCase {

    private let rest = 60.0
    private let maxHR = 190.0

    /// (gap-to-next-seconds, bpm). Starts at t=1000; each row lands gap seconds after the last.
    private func stream() -> [HRSample] {
        var ts = 1000
        var out: [HRSample] = []
        // ~700 samples → over the dense minReadings gate so `strain` isn't nil.
        for i in 0..<700 {
            let gap: Int
            switch i % 50 {
            case 10: gap = 30       // banked cadence
            case 25: gap = 300      // dropout wider than maxSampleGapMin (120 s)
            case 40: gap = 0        // zero-gap duplicate — credited fallbackSampleMin
            default: gap = 1        // live 1 Hz
            }
            ts += gap
            out.append(HRSample(ts: ts, bpm: 100 + (i % 70)))
        }
        return out
    }

    private func feed(_ hr: [HRSample], method: StrainScorer.Method) -> StrainScorer.LiveStrainAccumulator {
        var acc = StrainScorer.LiveStrainAccumulator(maxHR: maxHR, restingHR: rest,
                                                   method: method, sex: "male")
        for s in hr { acc.append(ts: s.ts, bpm: s.bpm) }
        return acc
    }

    /// The incremental fold's TRIMP equals the batch fold's — tolerance for summation-order last-ulp
    /// drift only (the accumulator rewrites the previous tail's term instead of summing in order).
    func testIncrementalTrimpMatchesBatchFold() {
        let hr = stream()
        let acc = feed(hr, method: .edwards)
        let batch = StrainScorer.edwardsTRIMP(
            hr, restingHR: rest, hrReserve: maxHR - rest,
            durations: StrainScorer.sampleDurationsMinutes(hr))
        XCTAssertEqual(acc.trimp, batch, accuracy: max(batch, 1) * 1e-12)
    }

    /// The reported strain equals `strain(_:)` on the same window — same gates, same log map.
    func testIncrementalStrainMatchesBatchEdwards() {
        let hr = stream()
        let acc = feed(hr, method: .edwards)
        let batch = StrainScorer.strain(hr, maxHR: maxHR, restingHR: rest,
                                        method: .edwards, sex: "male")
        XCTAssertNotNil(acc.strain)
        XCTAssertEqual(acc.strain!, batch!, accuracy: max(batch ?? 1, 1) * 1e-12)
    }

    /// Same equivalence under Banister — the floored-excess term is rewritten identically.
    func testIncrementalStrainMatchesBatchBanister() {
        let hr = stream()
        let acc = feed(hr, method: .banister)
        let batch = StrainScorer.strain(hr, maxHR: maxHR, restingHR: rest,
                                        method: .banister, sex: "male")
        XCTAssertNotNil(acc.strain)
        XCTAssertEqual(acc.strain!, batch!, accuracy: max(batch ?? 1, 1) * 1e-12)
    }

    /// `init(samples:)` — the rehydrate/config-change rebuild — folds to the same state as appends.
    func testFoldInitMatchesAppendFeed() {
        let hr = stream()
        let appended = feed(hr, method: .edwards)
        let folded = StrainScorer.LiveStrainAccumulator(samples: hr, maxHR: maxHR, restingHR: rest,
                                                        method: .edwards, sex: "male")
        XCTAssertEqual(appended.count, folded.count)
        XCTAssertEqual(appended.trimp, folded.trimp, accuracy: max(folded.trimp, 1) * 1e-12)
    }

    /// Below the dense/sparse gates the accumulator refuses like `strain` — nil, never a fake 0.
    func testBelowGatesRefuses() {
        var acc = StrainScorer.LiveStrainAccumulator(maxHR: maxHR, restingHR: rest)
        XCTAssertNil(acc.strain)
        // Sparse gate needs >= minSparseReadings AND >= minSpanSeconds: a burst of samples in
        // a too-short span refuses just like the batch path.
        var ts = 0
        for _ in 0..<(StrainScorer.minSparseReadings + 1) {
            ts += 1
            acc.append(ts: ts, bpm: 150)
        }
        XCTAssertNil(acc.strain)
        // And a too-low maxHR (HRR <= 0) refuses even with a dense stream.
        var low = StrainScorer.LiveStrainAccumulator(maxHR: 50, restingHR: rest)
        for s in stream() { low.append(ts: s.ts, bpm: s.bpm) }
        XCTAssertNil(low.strain)
    }
}
