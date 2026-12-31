import XCTest
@testable import StrandAnalytics
import WhoopStore

/// Which nights the Charge baselines are folded from (#2525 + measurement-method isolation).
///
/// The defect these pin: vendor-imported nightly values and MOVA's own computed values are different
/// measurement methods on different scales (a WHOOP export's HRV ~65–121 ms vs MOVA whole-night RMSSD
/// ~20–46 ms), and the old seeded merge folded them together — every own night read ~3–5 σ low and
/// Charge collapsed to ~0. The fix partitions the fold per measurement-method tag and anchors
/// cold-start on the method's population prior instead of on incompatible history.
/// Byte-identical twin: Kotlin `ChargeBaselinesTest` (same cases, same oracle literal).
final class ChargeBaselinesTests: XCTestCase {

    private let hrvCfg = Baselines.hrvCfg
    private let rhrCfg = Baselines.restingHRCfg

    /// `yyyy-MM-dd` for a day count from 1970-01-01 (Howard Hinnant's civil-from-days), so the cases need no
    /// calendar or time zone. The Kotlin twin uses `LocalDate.ofEpochDay`, which yields the same keys.
    private static func dayKey(_ epochDay: Int) -> String {
        let z = epochDay + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        let y = yoe + era * 400 + (m <= 2 ? 1 : 0)
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    /// 2026-09-30 as a day count from 1970-01-01.
    private static let anchorEpochDay = 20_726
    private static let anchor = dayKey(anchorEpochDay)

    private static let whoop = "whoop"          // the strap's method tag
    private static let watch = "apple-health"   // a second method's tag

    /// `count` consecutive nights ending `endBack` days before the anchor, all at `value`, under `tag`.
    private static func run(_ count: Int, endBack: Int, value: Double?,
                            tag: String = whoop) -> [(day: String, value: Double?, tag: String)] {
        (0..<count).map { i in
            (day: dayKey(anchorEpochDay - endBack - (count - 1 - i)), value: value, tag: tag)
        }
    }

    private static func history(_ own: [(day: String, value: Double?, tag: String)],
                                cfg: MetricCfg = Baselines.hrvCfg,
                                epoch: Double = 0) -> [String: ChargeBaselines.History] {
        ChargeBaselines.ownHistories(own: own, anchorDay: anchor, cfg: cfg, baselineEpoch: epoch)
    }

    // MARK: - The window

    func testTheAnchorIsTheDayItClaims() {
        XCTAssertEqual(Self.anchor, "2026-09-30")
    }

    /// The window holds the anchor and the 20 days before it; the 21st day back and any later day are out.
    func testTheWindowKeepsTwentyOneCalendarDaysEndingOnTheAnchor() {
        let own: [(day: String, value: Double?, tag: String)] = [
            (day: Self.dayKey(Self.anchorEpochDay - 21), value: 50, tag: Self.whoop),
            (day: Self.dayKey(Self.anchorEpochDay - 20), value: 51, tag: Self.whoop),
            (day: Self.anchor, value: 52, tag: Self.whoop),
            (day: Self.dayKey(Self.anchorEpochDay + 1), value: 53, tag: Self.whoop),
        ]
        let h = Self.history(own)[Self.whoop]!
        XCTAssertEqual(h.dayKeys, ["2026-09-10", "2026-09-30"])
        XCTAssertEqual(h.values, [51, 52])
        XCTAssertEqual(h.tag, Self.whoop)
    }

    /// A nil value registers the day as a missing night — it reaches the fold as a gap, not an absence.
    func testANightWithoutAValueStillRegistersTheDay() {
        let own = Self.run(2, endBack: 1, value: 50) + Self.run(1, endBack: 0, value: nil)
        let h = Self.history(own)[Self.whoop]!
        XCTAssertEqual(h.dayKeys.count, 3)
        XCTAssertEqual(h.values.last!, nil)
        XCTAssertEqual(h.ownValidNights, 2)
    }

    /// A repeated (day, tag) pair keeps the last value — deterministic regardless of input order.
    func testARepeatedDayKeepsItsLastValue() {
        let own: [(day: String, value: Double?, tag: String)] = [
            (day: Self.anchor, value: 48, tag: Self.whoop),
            (day: Self.anchor, value: 62, tag: Self.whoop),
        ]
        XCTAssertEqual(Self.history(own)[Self.whoop]!.values, [62])
    }

    /// Nights before the recalibration epoch are dropped by the fold, so they do not count as valid.
    func testNightsBeforeTheEpochDoNotCountAsValid() {
        let own = Self.run(30, endBack: 0, value: 60)
        let epoch = Double(Self.anchorEpochDay - 9) * 86_400   // the last ten own nights survive
        let h = Self.history(own, epoch: epoch)[Self.whoop]!
        XCTAssertEqual(h.dayKeys.count, 21, "in-window days still register — the fold drops them, not the report")
        XCTAssertEqual(h.ownValidNights, 10)
    }

    /// Nothing that cannot be placed on the calendar is folded.
    func testUnparseableKeysAreDroppedAndAnUnparseableAnchorYieldsNothing() {
        let own: [(day: String, value: Double?, tag: String)] = [
            (day: "garbage", value: 50, tag: Self.whoop),
            (day: Self.anchor, value: 51, tag: Self.whoop),
        ]
        XCTAssertEqual(Self.history(own)[Self.whoop]!.dayKeys, [Self.anchor])
        XCTAssertTrue(ChargeBaselines.ownHistories(own: own, anchorDay: "not-a-day", cfg: hrvCfg,
                                                 baselineEpoch: 0).isEmpty)
    }

    // MARK: - Method isolation (the reported defect)

    /// The same days under two method tags produce two independent histories — a night's value only ever
    /// folds under the method that measured it.
    func testEachMethodTagFoldsItsOwnNightsOnly() {
        let strap = Self.run(10, endBack: 0, value: 30, tag: Self.whoop)
        let watch = Self.run(10, endBack: 5, value: 65, tag: Self.watch)
        let hs = Self.history(strap + watch)
        XCTAssertEqual(Set(hs.keys), [Self.whoop, Self.watch])
        XCTAssertEqual(hs[Self.whoop]!.values.compactMap { $0 }, Array(repeating: 30, count: 10))
        XCTAssertEqual(hs[Self.watch]!.values.compactMap { $0 }, Array(repeating: 65, count: 10))
    }

    /// The production regression: own whole-night RMSSD ~20–46 ms (tag `whoop`) previously folded WITH
    /// WHOOP-exported vendor HRV ~65–121 ms into one baseline ≈ 75–80 ms, so every own night read
    /// ~3–5 σ low and Charge rendered 0. Now the vendor method cannot reach the own fold at all: the
    /// strap's baseline sits on the strap's own scale and a normal own night scores mid-range.
    func testVendorScaleValuesNeverContaminateTheOwnFold() {
        // Eleven valid own nights at the reported MOVA scale (under the 14-night trust gate — exactly
        // the failing window in the report).
        let ownHrv: [Double] = [20.3, 45.7, 22.8, 31.0, 38.4, 27.5, 41.2, 33.6, 25.9, 44.0, 29.7]
        let own = (0..<ownHrv.count).map { i in
            (day: Self.dayKey(Self.anchorEpochDay - (ownHrv.count - 1 - i)), value: ownHrv[i],
             tag: Self.whoop)
        }
        let h = Self.history(own)[Self.whoop]!
        let fold = Baselines.foldHistory(h.values, dayKeys: h.dayKeys, cfg: hrvCfg, baselineEpoch: 0)
        XCTAssertLessThan(fold.baseline, 50.0,
                          "the baseline sits on the MOVA scale (~30 ms), never dragged toward the vendor's ~75–80")
        // A typical own night now reads near baseline — |z| well under the ~3–5 σ the defect produced.
        XCTAssertLessThan(Baselines.deviation(30.0, state: fold).z.magnitude, 1.5)

        // Contrast with the defect itself: folding those same own nights TOGETHER with vendor-scale
        // values (what the removed seeded merge did) produces the contaminated baseline.
        var contaminatedValues: [Double?] = ownHrv.map { Optional($0) }
        var contaminatedKeys = h.dayKeys
        for i in 0..<18 {
            contaminatedValues.insert(65 + Double(i * 3 % 57), at: 0)
            contaminatedKeys.insert(Self.dayKey(Self.anchorEpochDay - 11 - i), at: 0)
        }
        let contaminated = Baselines.foldHistory(contaminatedValues, dayKeys: contaminatedKeys,
                                                 cfg: hrvCfg, baselineEpoch: 0)
        XCTAssertGreaterThan(contaminated.baseline, 55.0,
                             "sanity: the old merge really does inflate the baseline")
        XCTAssertGreaterThan(Baselines.deviation(30.0, state: contaminated).z.magnitude, 2.0,
                             "sanity: and reads a normal own night as a large negative deviation")
    }

    /// A repair pass folds the same in-window days as the 21-day tick — method isolation does not change
    /// which pass ran last.
    func testARepairPassFoldsTheSameInWindowDays() {
        var all = Self.run(60, endBack: 0, value: 45)
        for i in stride(from: 0, to: 60, by: 9) { all[i].value = nil }
        let repair = Self.history(all)[Self.whoop]!
        let tick = Self.history(Array(all.suffix(21)))[Self.whoop]!
        XCTAssertEqual(repair, tick)
    }

    // MARK: - Cold start (population prior)

    /// With no personal nights the resolved baselines are prior-anchored: scoreable immediately, the
    /// prior's mean and spread, nValid still 0 (the prior anchors the VALUE — it never fakes evidence).
    func testNoHistoryResolvesAPriorAnchoredBaseline() {
        let r = ChargeBaselines.resolveMethod(own: [], sourceByDay: [:], defaultTag: Self.whoop,
                                        anchorDay: Self.anchor, hrvEpoch: 0, recoveryEpoch: 0)
        XCTAssertEqual(r.tag, Self.whoop)
        for base in [r.hrv, r.restingHR, r.resp] {
            XCTAssertTrue(base.priorAnchored)
            XCTAssertTrue(base.scoreable)
            XCTAssertFalse(base.usable, "the prior anchors the value; it must not pretend to be personal evidence")
            XCTAssertEqual(base.nValid, 0)
        }
        XCTAssertEqual(r.hrv.baseline, Baselines.metricPriors["hrv"]!.mean, accuracy: 1e-9)
    }

    /// 1–3 valid own nights blend prior + personal evidence; at `minNightsSeed` the blend is exactly the
    /// personal fold (`priorAnchored` clears) — the progressive handoff the spec requires.
    func testThePriorBlendHandsOverAtTheSeedGate() {
        let prior = Baselines.metricPriors["hrv"]!
        for n in 0...Baselines.minNightsSeed {
            let own = Self.run(n, endBack: 0, value: 60)
            let h = Self.history(own)[Self.whoop]
            let fold = Baselines.applyPrior(
                Baselines.foldHistory(h?.values ?? [], dayKeys: h?.dayKeys ?? [], cfg: hrvCfg,
                                      baselineEpoch: 0), prior: prior)
            XCTAssertEqual(fold.nValid, n)
            if n < Baselines.minNightsSeed {
                XCTAssertTrue(fold.priorAnchored, "n=\(n) must stay prior-anchored")
                XCTAssertTrue(fold.scoreable)
            } else {
                XCTAssertFalse(fold.priorAnchored, "at the seed gate the prior adds nothing")
                XCTAssertTrue(fold.usable)
            }
        }
        // n=1: the blend is exactly (1·own + 3·prior)/4.
        let one = Self.run(1, endBack: 0, value: 60)
        let h = Self.history(one)[Self.whoop]!
        let fold = Baselines.applyPrior(
                Baselines.foldHistory(h.values, dayKeys: h.dayKeys, cfg: hrvCfg,
                                      baselineEpoch: 0), prior: prior)
        XCTAssertEqual(fold.baseline, (60.0 + 3 * prior.mean) / 4.0, accuracy: 1e-9)
    }

    // MARK: - Legacy signatures (signature-stable companions kept for the declared pair)

    /// The pre-method-isolation `history(imported:…)` signature folds own nights only: imported rows
    /// are a different measurement method and are counted in `importedNights`, never folded.
    func testHistoryIgnoresImportedRowsUnderMethodIsolation() {
        let imported = Self.run(18, endBack: 0, value: 80).map { (day: $0.day, value: $0.value) }
        let own = Self.run(4, endBack: 0, value: 30).map { (day: $0.day, value: $0.value) }
        let h = ChargeBaselines.history(imported: imported, own: own, anchorDay: Self.anchor,
                                        cfg: hrvCfg, baselineEpoch: 0)
        XCTAssertEqual(h.dayKeys.count, 4)
        XCTAssertEqual(h.ownValidNights, 4)
        XCTAssertFalse(h.seededByImport, "vendor nights never seed an own-method fold")
        XCTAssertEqual(h.importedNights, 18, "seen but not folded — diagnostic only")
    }

    // MARK: - Resolved (the dashboard's view)

    private static func row(_ back: Int, rhr: Int?, hrv: Double? = 50) -> DailyMetric {
        DailyMetric(day: dayKey(anchorEpochDay - back), totalSleepMin: nil, efficiency: nil,
                    deepMin: nil, remMin: nil, lightMin: nil, disturbances: nil, restingHr: rhr,
                    avgHrv: hrv, recovery: nil, strain: nil, exerciseCount: nil)
    }

    /// Resting HR follows the Charge-wide recalibration epoch in the dashboard as it does in the engine.
    func testResolveFoldsRestingHROnTheRecoveryEpoch() {
        let own = (0..<20).map { Self.row($0, rhr: $0 < 5 ? 50 : 60) }
        let epoch = Double(Self.anchorEpochDay - 4) * 86_400
        let r = ChargeBaselines.resolveMethod(own: own, sourceByDay: [:], defaultTag: Self.whoop,
                                        anchorDay: Self.anchor, hrvEpoch: 0, recoveryEpoch: epoch)
        XCTAssertEqual(r.restingHR.nValid, 5)
        XCTAssertEqual(r.restingHR.baseline, 50, accuracy: 1e-9)
        XCTAssertEqual(r.hrv.nValid, 20)
    }

    /// The resolved tag defaults to the method that owns the NEWEST in-window own night — a surface
    /// asking for "today's baseline" gets the method that measured it. `forTag` overrides.
    func testResolvePicksTheTagOfTheNewestNightAndForTagOverrides() {
        // strap nights up to 3 days back, then a watch night on the anchor.
        var own = (1...10).map { Self.row($0, rhr: 55, hrv: 40) }
        own.append(Self.row(0, rhr: 58, hrv: 44))
        var sources: [String: String] = [:]
        for m in own.dropLast() { sources[m.day] = "my-whoop" }
        sources[own.last!.day] = "apple-health"

        let newest = ChargeBaselines.resolveMethod(own: own, sourceByDay: sources, defaultTag: Self.whoop,
                                             anchorDay: Self.anchor, hrvEpoch: 0, recoveryEpoch: 0)
        XCTAssertEqual(newest.tag, Self.watch)
        XCTAssertEqual(newest.hrvHistory.values.compactMap { $0 }, [44],
                       "the watch-method fold holds only the watch-owned night")

        let forced = ChargeBaselines.resolveMethod(own: own, sourceByDay: sources, defaultTag: Self.whoop,
                                             forTag: Self.whoop, anchorDay: Self.anchor,
                                             hrvEpoch: 0, recoveryEpoch: 0)
        XCTAssertEqual(forced.tag, Self.whoop)
        XCTAssertEqual(forced.hrv.nValid, 10)
        XCTAssertEqual(forced.hrv.baseline, 40, accuracy: 1e-9)
    }

    /// A day without provenance falls back to the default tag — old rows written before provenance
    /// existed still fold under the strap's method.
    func testDaysWithoutProvenanceFoldUnderTheDefaultTag() {
        let own = (0..<5).map { Self.row($0, rhr: 55, hrv: 40) }
        let r = ChargeBaselines.resolveMethod(own: own, sourceByDay: [:], defaultTag: Self.whoop,
                                        anchorDay: Self.anchor, hrvEpoch: 0, recoveryEpoch: 0)
        XCTAssertEqual(r.tag, Self.whoop)
        XCTAssertEqual(r.hrv.nValid, 5)
    }

    // MARK: - Diagnostic line

    func testLogLineNamesEachMetricsComposition() {
        let thin = ChargeBaselines.History(dayKeys: [], values: [], seededByImport: false,
                                           ownValidNights: 9, importedNights: 0)
        let deep = ChargeBaselines.History(dayKeys: [], values: [], seededByImport: false,
                                           ownValidNights: 45, importedNights: 0)
        XCTAssertEqual(ChargeBaselines.logLine(anchorDay: "2026-09-30",
                                               hrv: deep, restingHR: thin, resp: deep, skin: deep),
                       "charge baseline anchor=2026-09-30 window=21d " +
                       "hrv=own/45 rhr=own/9 resp=own/45 skin=own/45")
    }

    // MARK: - Oracle (shared with Kotlin)

    /// A deterministic spread of tagged own histories, anchors and epochs. The same generator runs in the
    /// Kotlin twin and both assert the same literal, so either side drifting fails its own suite.
    static func oracleLines() -> [String] {
        var s: UInt64 = 2525
        func next() -> Int {
            s = s &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(s >> 33)
        }
        let tags = ["whoop", "apple-health", "oura"]
        var lines: [String] = []
        for c in 0..<40 {
            let anchorDay = 20_089 + next() % 400
            var own: [(day: String, value: Double?, tag: String)] = []
            let nOwn = next() % 30
            let ownEndBack = next() % 10
            for i in 0..<nOwn {
                let value: Double? = next() % 8 == 0 ? nil : 35 + Double(next() % 80) / 2
                own.append((day: dayKey(anchorDay - ownEndBack - (nOwn - 1 - i)), value: value,
                            tag: tags[next() % tags.count]))
            }
            if next() % 7 == 0 { own.append((day: dayKey(anchorDay + 1), value: 50, tag: tags[0])) }
            let epoch = next() % 5 == 0 ? Double(anchorDay - next() % 60) * 86_400 : 0
            let hs = ChargeBaselines.ownHistories(own: own, anchorDay: dayKey(anchorDay),
                                                  cfg: Baselines.hrvCfg, baselineEpoch: epoch)
            for tag in hs.keys.sorted() {
                let h = hs[tag]!
                let present = h.values.compactMap { $0 }
                lines.append("c=\(c) tag=\(tag) anchor=\(dayKey(anchorDay)) n=\(h.dayKeys.count) " +
                             "first=\(h.dayKeys.first ?? "-") last=\(h.dayKeys.last ?? "-") " +
                             "own=\(h.ownValidNights) nils=\(h.values.count - present.count) " +
                             "sum=\(String(format: "%.1f", present.reduce(0, +)))")
            }
        }
        return lines
    }

    func testOracleSpread() {
        XCTAssertEqual(Self.oracleLines().joined(separator: "\n"), Self.oracleLiteral)
    }

    static let oracleLiteral = """
    c=0 tag=apple-health anchor=2026-01-25 n=3 first=2026-01-18 last=2026-01-21 own=3 nils=0 sum=190.5
    c=0 tag=oura anchor=2026-01-25 n=1 first=2026-01-17 last=2026-01-17 own=1 nils=0 sum=43.0
    c=0 tag=whoop anchor=2026-01-25 n=1 first=2026-01-19 last=2026-01-19 own=1 nils=0 sum=39.5
    c=1 tag=apple-health anchor=2025-08-12 n=5 first=2025-07-25 last=2025-08-05 own=5 nils=0 sum=316.5
    c=1 tag=oura anchor=2025-08-12 n=10 first=2025-07-23 last=2025-08-11 own=10 nils=0 sum=559.0
    c=1 tag=whoop anchor=2025-08-12 n=6 first=2025-07-27 last=2025-08-12 own=6 nils=0 sum=373.0
    c=2 tag=apple-health anchor=2025-04-15 n=5 first=2025-04-02 last=2025-04-10 own=2 nils=3 sum=138.5
    c=2 tag=oura anchor=2025-04-15 n=5 first=2025-03-31 last=2025-04-09 own=3 nils=2 sum=148.5
    c=2 tag=whoop anchor=2025-04-15 n=2 first=2025-03-30 last=2025-04-07 own=2 nils=0 sum=103.5
    c=4 tag=whoop anchor=2025-01-30 n=2 first=2025-01-29 last=2025-01-30 own=2 nils=0 sum=112.5
    c=5 tag=apple-health anchor=2025-01-19 n=1 first=2025-01-10 last=2025-01-10 own=1 nils=0 sum=59.5
    c=5 tag=oura anchor=2025-01-19 n=4 first=2025-01-11 last=2025-01-14 own=3 nils=1 sum=136.0
    c=5 tag=whoop anchor=2025-01-19 n=4 first=2025-01-15 last=2025-01-18 own=4 nils=0 sum=222.5
    c=6 tag=apple-health anchor=2025-07-31 n=7 first=2025-07-13 last=2025-07-31 own=5 nils=2 sum=283.5
    c=6 tag=oura anchor=2025-07-31 n=9 first=2025-07-11 last=2025-07-28 own=7 nils=2 sum=434.0
    c=6 tag=whoop anchor=2025-07-31 n=5 first=2025-07-22 last=2025-07-29 own=4 nils=1 sum=238.5
    c=7 tag=apple-health anchor=2025-06-18 n=1 first=2025-06-13 last=2025-06-13 own=1 nils=0 sum=56.0
    c=7 tag=oura anchor=2025-06-18 n=1 first=2025-06-14 last=2025-06-14 own=1 nils=0 sum=56.0
    c=7 tag=whoop anchor=2025-06-18 n=2 first=2025-06-15 last=2025-06-16 own=2 nils=0 sum=106.0
    c=9 tag=apple-health anchor=2025-05-28 n=5 first=2025-05-13 last=2025-05-21 own=4 nils=1 sum=173.5
    c=9 tag=oura anchor=2025-05-28 n=10 first=2025-05-09 last=2025-05-25 own=8 nils=2 sum=452.0
    c=9 tag=whoop anchor=2025-05-28 n=3 first=2025-05-08 last=2025-05-24 own=1 nils=2 sum=42.5
    c=10 tag=apple-health anchor=2025-04-30 n=4 first=2025-04-11 last=2025-04-22 own=4 nils=0 sum=193.0
    c=10 tag=oura anchor=2025-04-30 n=6 first=2025-04-14 last=2025-04-26 own=4 nils=2 sum=232.5
    c=10 tag=whoop anchor=2025-04-30 n=7 first=2025-04-10 last=2025-04-25 own=6 nils=1 sum=347.0
    c=11 tag=apple-health anchor=2025-11-09 n=2 first=2025-10-29 last=2025-11-04 own=1 nils=1 sum=73.0
    c=11 tag=oura anchor=2025-11-09 n=5 first=2025-11-01 last=2025-11-07 own=4 nils=1 sum=197.5
    c=11 tag=whoop anchor=2025-11-09 n=3 first=2025-10-30 last=2025-11-03 own=3 nils=0 sum=125.0
    c=12 tag=apple-health anchor=2026-01-21 n=4 first=2026-01-02 last=2026-01-14 own=2 nils=0 sum=214.5
    c=12 tag=oura anchor=2026-01-21 n=3 first=2026-01-08 last=2026-01-12 own=3 nils=0 sum=181.5
    c=12 tag=whoop anchor=2026-01-21 n=7 first=2026-01-01 last=2026-01-13 own=5 nils=2 sum=291.5
    c=13 tag=apple-health anchor=2025-02-14 n=6 first=2025-01-26 last=2025-02-06 own=4 nils=2 sum=202.5
    c=13 tag=oura anchor=2025-02-14 n=4 first=2025-01-30 last=2025-02-05 own=4 nils=0 sum=223.5
    c=13 tag=whoop anchor=2025-02-14 n=6 first=2025-01-25 last=2025-02-09 own=6 nils=0 sum=340.5
    c=14 tag=apple-health anchor=2025-12-24 n=7 first=2025-12-04 last=2025-12-16 own=5 nils=2 sum=231.5
    c=14 tag=oura anchor=2025-12-24 n=4 first=2025-12-06 last=2025-12-17 own=3 nils=1 sum=150.0
    c=14 tag=whoop anchor=2025-12-24 n=3 first=2025-12-08 last=2025-12-15 own=3 nils=0 sum=152.5
    c=15 tag=apple-health anchor=2025-03-08 n=6 first=2025-02-19 last=2025-03-01 own=5 nils=1 sum=295.0
    c=15 tag=oura anchor=2025-03-08 n=4 first=2025-02-22 last=2025-02-28 own=3 nils=1 sum=163.5
    c=15 tag=whoop anchor=2025-03-08 n=5 first=2025-02-16 last=2025-03-02 own=5 nils=0 sum=303.0
    c=16 tag=apple-health anchor=2025-10-29 n=8 first=2025-10-11 last=2025-10-28 own=8 nils=0 sum=414.0
    c=16 tag=oura anchor=2025-10-29 n=4 first=2025-10-12 last=2025-10-21 own=4 nils=0 sum=239.0
    c=16 tag=whoop anchor=2025-10-29 n=7 first=2025-10-10 last=2025-10-24 own=6 nils=1 sum=307.0
    c=17 tag=apple-health anchor=2026-01-22 n=4 first=2026-01-12 last=2026-01-16 own=4 nils=0 sum=245.5
    c=17 tag=oura anchor=2026-01-22 n=9 first=2026-01-02 last=2026-01-17 own=8 nils=1 sum=444.0
    c=17 tag=whoop anchor=2026-01-22 n=4 first=2026-01-06 last=2026-01-18 own=4 nils=0 sum=215.5
    c=18 tag=apple-health anchor=2025-04-25 n=4 first=2025-04-11 last=2025-04-16 own=2 nils=2 sum=93.5
    c=18 tag=oura anchor=2025-04-25 n=2 first=2025-04-12 last=2025-04-17 own=2 nils=0 sum=103.0
    c=18 tag=whoop anchor=2025-04-25 n=1 first=2025-04-15 last=2025-04-15 own=1 nils=0 sum=64.5
    c=19 tag=apple-health anchor=2025-10-23 n=4 first=2025-10-14 last=2025-10-20 own=3 nils=1 sum=149.0
    c=19 tag=oura anchor=2025-10-23 n=7 first=2025-10-08 last=2025-10-21 own=7 nils=0 sum=391.0
    c=19 tag=whoop anchor=2025-10-23 n=3 first=2025-10-09 last=2025-10-17 own=2 nils=1 sum=93.0
    c=20 tag=oura anchor=2025-04-07 n=1 first=2025-04-01 last=2025-04-01 own=1 nils=0 sum=38.0
    c=20 tag=whoop anchor=2025-04-07 n=3 first=2025-04-02 last=2025-04-04 own=2 nils=1 sum=90.0
    c=21 tag=apple-health anchor=2025-03-13 n=4 first=2025-02-23 last=2025-03-06 own=4 nils=0 sum=198.5
    c=21 tag=oura anchor=2025-03-13 n=5 first=2025-02-24 last=2025-03-03 own=4 nils=1 sum=177.5
    c=21 tag=whoop anchor=2025-03-13 n=5 first=2025-02-21 last=2025-03-05 own=4 nils=1 sum=189.5
    c=22 tag=apple-health anchor=2025-10-29 n=7 first=2025-10-15 last=2025-10-24 own=6 nils=1 sum=311.0
    c=22 tag=oura anchor=2025-10-29 n=4 first=2025-10-12 last=2025-10-22 own=4 nils=0 sum=210.5
    c=22 tag=whoop anchor=2025-10-29 n=2 first=2025-10-14 last=2025-10-18 own=2 nils=0 sum=132.5
    c=23 tag=apple-health anchor=2025-09-19 n=4 first=2025-08-31 last=2025-09-18 own=3 nils=1 sum=159.5
    c=23 tag=oura anchor=2025-09-19 n=10 first=2025-09-01 last=2025-09-16 own=9 nils=1 sum=536.5
    c=23 tag=whoop anchor=2025-09-19 n=6 first=2025-09-03 last=2025-09-19 own=5 nils=1 sum=289.5
    c=24 tag=apple-health anchor=2025-11-29 n=4 first=2025-11-11 last=2025-11-20 own=4 nils=0 sum=224.0
    c=24 tag=oura anchor=2025-11-29 n=4 first=2025-11-09 last=2025-11-18 own=4 nils=0 sum=202.5
    c=24 tag=whoop anchor=2025-11-29 n=4 first=2025-11-12 last=2025-11-19 own=3 nils=1 sum=181.0
    c=25 tag=apple-health anchor=2025-03-23 n=7 first=2025-03-04 last=2025-03-16 own=5 nils=2 sum=252.0
    c=25 tag=oura anchor=2025-03-23 n=4 first=2025-03-03 last=2025-03-14 own=3 nils=1 sum=152.5
    c=25 tag=whoop anchor=2025-03-23 n=3 first=2025-03-05 last=2025-03-15 own=3 nils=0 sum=181.5
    c=26 tag=apple-health anchor=2025-11-20 n=3 first=2025-11-02 last=2025-11-08 own=3 nils=0 sum=178.5
    c=26 tag=oura anchor=2025-11-20 n=9 first=2025-11-04 last=2025-11-16 own=8 nils=1 sum=442.5
    c=26 tag=whoop anchor=2025-11-20 n=5 first=2025-11-05 last=2025-11-18 own=5 nils=0 sum=206.0
    c=27 tag=apple-health anchor=2025-11-25 n=3 first=2025-11-15 last=2025-11-25 own=3 nils=0 sum=170.5
    c=27 tag=oura anchor=2025-11-25 n=4 first=2025-11-19 last=2025-11-24 own=3 nils=1 sum=176.0
    c=27 tag=whoop anchor=2025-11-25 n=4 first=2025-11-16 last=2025-11-22 own=3 nils=1 sum=136.5
    c=28 tag=apple-health anchor=2025-11-11 n=3 first=2025-10-31 last=2025-11-03 own=3 nils=0 sum=138.5
    c=28 tag=whoop anchor=2025-11-11 n=3 first=2025-10-29 last=2025-11-01 own=2 nils=1 sum=141.5
    c=29 tag=apple-health anchor=2025-06-24 n=3 first=2025-06-06 last=2025-06-09 own=0 nils=2 sum=54.0
    c=29 tag=oura anchor=2025-06-24 n=7 first=2025-06-04 last=2025-06-15 own=0 nils=0 sum=336.0
    c=29 tag=whoop anchor=2025-06-24 n=3 first=2025-06-05 last=2025-06-16 own=0 nils=0 sum=159.5
    c=30 tag=apple-health anchor=2025-02-07 n=5 first=2025-01-23 last=2025-02-02 own=3 nils=2 sum=135.5
    c=30 tag=oura anchor=2025-02-07 n=5 first=2025-01-18 last=2025-02-03 own=5 nils=0 sum=206.0
    c=30 tag=whoop anchor=2025-02-07 n=7 first=2025-01-19 last=2025-01-31 own=6 nils=1 sum=316.5
    c=31 tag=apple-health anchor=2025-11-06 n=2 first=2025-11-02 last=2025-11-03 own=2 nils=0 sum=121.5
    c=31 tag=whoop anchor=2025-11-06 n=2 first=2025-11-04 last=2025-11-05 own=2 nils=0 sum=126.0
    c=32 tag=apple-health anchor=2025-06-08 n=8 first=2025-05-19 last=2025-06-04 own=8 nils=0 sum=448.0
    c=32 tag=oura anchor=2025-06-08 n=6 first=2025-05-20 last=2025-06-05 own=6 nils=0 sum=306.5
    c=32 tag=whoop anchor=2025-06-08 n=4 first=2025-05-26 last=2025-06-03 own=4 nils=0 sum=228.0
    c=33 tag=apple-health anchor=2025-10-21 n=5 first=2025-10-01 last=2025-10-09 own=4 nils=1 sum=217.0
    c=33 tag=oura anchor=2025-10-21 n=3 first=2025-10-05 last=2025-10-11 own=2 nils=1 sum=90.0
    c=33 tag=whoop anchor=2025-10-21 n=5 first=2025-10-04 last=2025-10-13 own=5 nils=0 sum=268.5
    c=34 tag=apple-health anchor=2025-12-09 n=7 first=2025-11-19 last=2025-12-03 own=6 nils=1 sum=336.0
    c=34 tag=oura anchor=2025-12-09 n=5 first=2025-11-24 last=2025-11-29 own=5 nils=0 sum=260.0
    c=34 tag=whoop anchor=2025-12-09 n=3 first=2025-11-23 last=2025-12-02 own=3 nils=0 sum=131.5
    c=35 tag=apple-health anchor=2025-09-13 n=6 first=2025-08-24 last=2025-09-04 own=6 nils=0 sum=338.5
    c=35 tag=oura anchor=2025-09-13 n=3 first=2025-08-25 last=2025-09-03 own=1 nils=2 sum=39.0
    c=35 tag=whoop anchor=2025-09-13 n=3 first=2025-08-27 last=2025-08-31 own=2 nils=1 sum=117.0
    c=36 tag=apple-health anchor=2025-06-24 n=8 first=2025-06-06 last=2025-06-20 own=8 nils=0 sum=417.5
    c=36 tag=oura anchor=2025-06-24 n=6 first=2025-06-04 last=2025-06-23 own=4 nils=2 sum=209.5
    c=36 tag=whoop anchor=2025-06-24 n=7 first=2025-06-08 last=2025-06-24 own=4 nils=3 sum=183.5
    c=37 tag=apple-health anchor=2025-11-29 n=3 first=2025-11-16 last=2025-11-20 own=3 nils=0 sum=167.5
    c=37 tag=oura anchor=2025-11-29 n=3 first=2025-11-14 last=2025-11-17 own=3 nils=0 sum=189.5
    c=37 tag=whoop anchor=2025-11-29 n=6 first=2025-11-10 last=2025-11-21 own=6 nils=0 sum=272.0
    c=38 tag=apple-health anchor=2025-09-12 n=9 first=2025-08-23 last=2025-09-07 own=7 nils=2 sum=363.5
    c=38 tag=oura anchor=2025-09-12 n=4 first=2025-08-24 last=2025-09-09 own=4 nils=0 sum=231.5
    c=38 tag=whoop anchor=2025-09-12 n=5 first=2025-08-26 last=2025-09-04 own=4 nils=1 sum=207.5
    c=39 tag=apple-health anchor=2025-05-24 n=1 first=2025-05-20 last=2025-05-20 own=1 nils=0 sum=46.5
    c=39 tag=oura anchor=2025-05-24 n=2 first=2025-05-18 last=2025-05-19 own=2 nils=0 sum=111.5
    """
}
