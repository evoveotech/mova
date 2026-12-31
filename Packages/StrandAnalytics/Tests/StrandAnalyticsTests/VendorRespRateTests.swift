import XCTest
@testable import StrandAnalytics
import WhoopProtocol
import WhoopStore

/// A strap that MEASURES its own respiratory rate (the Oura ring's 0x6A `breath`) supplies the night's
/// `respRateBpm` instead of MOVA's RSA-from-R-R estimate — and the personal baseline that value feeds is
/// scoped to the current device era, so a strap switch is not read as physiology.
final class VendorRespRateTests: XCTestCase {
    private let profile = UserProfile(weightKg: 75, heightCm: 178, age: 30, sex: "male")
    private let ring = "oura-2H3B2405003655"

    // MARK: - fixtures

    private func nightStreams(start: Int, end: Int) -> (hr: [HRSample], rr: [RRInterval]) {
        let hr = stride(from: start, to: end, by: 30).map { HRSample(ts: $0, bpm: 52 + ($0 / 300) % 4) }
        var i = 0
        let rr = stride(from: start, to: end, by: 2).map { ts -> RRInterval in
            defer { i += 1 }
            return RRInterval(ts: ts, rrMs: 1080 + (i % 6) * 8)
        }
        return (hr, rr)
    }

    private func hypnogram(start: Int) -> [StageSegment] {
        var t = start
        func seg(_ mins: Int, _ stage: String) -> StageSegment {
            let s = StageSegment(start: t, end: t + mins * 60, stage: stage); t += mins * 60; return s
        }
        return [seg(20, "wake"), seg(100, "light"), seg(60, "deep"), seg(60, "light"),
                seg(60, "rem"), seg(120, "light"), seg(60, "deep"), seg(60, "rem"),
                seg(40, "light"), seg(20, "wake")]
    }

    /// Ring respiration rows at `everyS` spacing across `[start, start + durationS)`, cycling through
    /// the 0.125-step values a real night holds.
    private func ringRows(start: Int, durationS: Int, everyS: Int = 296,
                          bpms: [Double] = [14.25, 14.5, 14.625, 14.75, 15.0]) -> [RespSample] {
        stride(from: 0, to: durationS, by: everyS).enumerated().map { i, off in
            RespSample(ts: start + off,
                       raw: OuraRespScale.milliBpm(fromBreathsPerMin: bpms[i % bpms.count]),
                       unit: OuraRespScale.unitTag)
        }
    }

    // MARK: - The nightly value

    /// The median of the rows inside the session, in bpm — the same statistic the ledger this decode was
    /// validated with used.
    func testNightlyValueIsTheMedianOfTheInSessionRows() {
        let start = 1_754_000_000
        let rows = ringRows(start: start, durationS: 8 * 3_600)
        let v = AnalyticsEngine.vendorRespRateBpm(rows, sessions: [(start: start, end: start + 8 * 3_600)])
        XCTAssertNotNil(v)
        XCTAssertEqual(v ?? 0, 14.625, accuracy: 1e-9)
    }

    /// Rows outside the in-bed window are not part of the night. A daytime tail must not drag it.
    func testRowsOutsideTheSessionAreIgnored() {
        let start = 1_754_000_000
        let night = ringRows(start: start, durationS: 8 * 3_600, bpms: [14.5])
        let daytime = ringRows(start: start + 12 * 3_600, durationS: 4 * 3_600, bpms: [22.0])
        let v = AnalyticsEngine.vendorRespRateBpm(night + daytime,
                                                  sessions: [(start: start, end: start + 8 * 3_600)])
        XCTAssertEqual(v ?? 0, 14.5, accuracy: 1e-9)
    }

    /// A fragment of a night is not a night. The ledger's two thin captures (0.6 h and 2.0 h of
    /// coverage) are exactly the rows that must not enter a personal baseline as though they described
    /// the night — the gate is on SPAN, not on row count, because the record cadence is not constant.
    func testAFragmentOfANightIsRefused() {
        let start = 1_754_000_000
        let session = (start: start, end: start + 8 * 3_600)
        // 36 minutes of dense (30 s) rows: many rows, far too little of the night.
        let dense = ringRows(start: start + 7 * 3_600, durationS: 36 * 60, everyS: 30)
        XCTAssertGreaterThan(dense.count, 60, "fixture sanity: row COUNT alone would pass any count gate")
        XCTAssertNil(AnalyticsEngine.vendorRespRateBpm(dense, sessions: [session]))

        // Two hours of the same night does clear the one-hour span floor.
        let twoHours = ringRows(start: start + 6 * 3_600, durationS: 2 * 3_600, everyS: 296)
        XCTAssertNotNil(AnalyticsEngine.vendorRespRateBpm(twoHours, sessions: [session]))
    }

    /// One corrupt record can never publish an impossible rate: the median must land in the same
    /// plausible band the RSA path is clamped to.
    func testAnImplausibleMedianIsRefused() {
        let start = 1_754_000_000
        let rows = ringRows(start: start, durationS: 8 * 3_600, bpms: [31.875])   // the wire's ceiling
        XCTAssertNil(AnalyticsEngine.vendorRespRateBpm(rows, sessions: [(start: start,
                                                                        end: start + 8 * 3_600)]))
    }

    func testNoRowsAndNoSessionsYieldNothing() {
        let start = 1_754_000_000
        XCTAssertNil(AnalyticsEngine.vendorRespRateBpm([], sessions: [(start: start, end: start + 3_600)]))
        XCTAssertNil(AnalyticsEngine.vendorRespRateBpm(ringRows(start: start, durationS: 8 * 3_600),
                                                       sessions: []))
    }

    // MARK: - Through analyzeDay, on the night shape a ring actually produces

    /// A ring night: no gravity, staged from the ring's OWN hypnogram (#804 Fix A). With the ring's
    /// respiration rows it reports the ring's measured rate; without them the day falls back to the RSA
    /// estimate, which is what every WHOOP night keeps doing.
    func testAnalyzeDayPrefersTheDeviceMeasuredRate() {
        let day = "2026-08-14"
        let dayStart = AnalyticsEngine.dayStartUtcSeconds(day)
        let sleepStart = dayStart - 4 * 3_600
        let sleepEnd = sleepStart + 600 * 60
        let s = nightStreams(start: sleepStart, end: sleepEnd)
        let provided = [SleepSession(start: sleepStart, end: sleepEnd, efficiency: 0.75,
                                     stages: hypnogram(start: sleepStart), restingHR: nil, avgHRV: nil)]
        let rows = ringRows(start: sleepStart, durationS: 600 * 60)

        let withVendor = AnalyticsEngine.analyzeDay(day: day, hr: s.hr, rr: s.rr, vendorResp: rows,
                                                    profile: profile, providedSleep: provided)
        XCTAssertEqual(withVendor.daily.respRateBpm ?? 0, 14.625, accuracy: 1e-9)

        let without = AnalyticsEngine.analyzeDay(day: day, hr: s.hr, rr: s.rr,
                                                 profile: profile, providedSleep: provided)
        XCTAssertNotEqual(without.daily.respRateBpm ?? -1, 14.625,
                          "without the rows the day must not report the device rate")
    }

    /// Passing no vendor rows leaves every field of the day byte-identical to omitting the parameter —
    /// the guarantee that every WHOOP night is untouched by this change.
    func testEmptyVendorRespIsByteIdenticalToOmitting() {
        let day = "2026-08-14"
        let dayStart = AnalyticsEngine.dayStartUtcSeconds(day)
        let sleepStart = dayStart - 4 * 3_600
        let s = nightStreams(start: sleepStart, end: sleepStart + 600 * 60)
        let provided = [SleepSession(start: sleepStart, end: sleepStart + 600 * 60, efficiency: 0.75,
                                     stages: hypnogram(start: sleepStart), restingHR: nil, avgHRV: nil)]

        let omitted = AnalyticsEngine.analyzeDay(day: day, hr: s.hr, rr: s.rr,
                                                 profile: profile, providedSleep: provided)
        let empty = AnalyticsEngine.analyzeDay(day: day, hr: s.hr, rr: s.rr, vendorResp: [],
                                               profile: profile, providedSleep: provided)
        XCTAssertEqual(omitted.daily, empty.daily)
    }

    // MARK: - The baseline the value feeds

    /// The composition IntelligenceEngine performs, pinned here because the wiring itself lives in the
    /// app target where no test runs: a respiration history that crosses measurement methods must fold
    /// PER METHOD, never pooled. WHOOP-strap own nights read ~16.1 (RSA estimate) and the ring's own
    /// measured rate reads ~14.6; pooled, the switch reads as a multi-sigma drop — a device artifact
    /// scored as physiology. Since the method-isolation rework the partition is per tag, which subsumes
    /// #459's era boundary (it also separates methods within one brand and across alternating devices).
    func testRespBaselineFoldsTheCurrentMeasurementMethodOnly() {
        guard let cfg = Baselines.metricCfg["resp"] else { return XCTFail("no resp cfg") }
        var nights: [(day: String, value: Double?, tag: String)] = []
        // 20 strap-method nights at ~16.1, then 10 ring-method nights at ~14.6.
        for i in 0..<30 {
            let day = String(format: "2026-07-%02d", i + 1)
            let isRing = i >= 20
            nights.append((day: day, value: isRing ? 14.6 : 16.1,
                           tag: Baselines.measurementMethodBucket(isRing ? ring : "my-whoop")))
        }
        let anchor = "2026-07-30"
        let histories = ChargeBaselines.ownHistories(own: nights, anchorDay: anchor, cfg: cfg,
                                                     baselineEpoch: 0)
        XCTAssertEqual(Set(histories.keys), ["whoop", "oura"],
                       "the two methods must produce two independent folds")

        let ringH = histories["oura"]!
        let scoped = Baselines.foldHistory(ringH.values, dayKeys: ringH.dayKeys, cfg: cfg,
                                           baselineEpoch: 0)
        let pooled = Baselines.foldHistory(nights.map(\.value), dayKeys: nights.map(\.day),
                                           cfg: cfg, baselineEpoch: 0)
        XCTAssertEqual(ringH.values.compactMap { $0 }.count, 10)
        XCTAssertEqual(scoped.baseline, 14.6, accuracy: 0.05,
                       "the method-scoped baseline sits on the ring's own nights")
        XCTAssertGreaterThan(pooled.baseline, scoped.baseline + 0.2,
                             "the pooled baseline is dragged up by the other method — the defect")
        // And the consequence that matters: against the pooled baseline a normal ring night reads as a
        // large deviation, which is what would reach the illness watch.
        XCTAssertLessThan(Baselines.deviation(14.6, state: scoped).z.magnitude, 1.0)
        XCTAssertGreaterThan(Baselines.deviation(14.6, state: pooled).z.magnitude, 1.0)
    }

    /// A single-method history produces a single fold: every WHOOP-origin id buckets to "whoop", so an
    /// existing user's baseline folds exactly as it did before.
    func testASingleMethodHistoryStaysOneFold() {
        let days = (1...30).map { (day: String(format: "2026-07-%02d", $0), value: 16.0,
                                   tag: Baselines.measurementMethodBucket(
                                       $0 % 2 == 0 ? "my-whoop" : "whoop-EA:DC:0C:67:20:04")) }
        let histories = ChargeBaselines.ownHistories(own: days, anchorDay: "2026-07-30",
                                                     cfg: Baselines.respCfg, baselineEpoch: 0)
        XCTAssertEqual(Set(histories.keys), ["whoop"])
        XCTAssertEqual(histories["whoop"]!.values.compactMap { $0 }.count, 21,
                       "the window keeps the newest 21 of the 30 nights")
    }
}
