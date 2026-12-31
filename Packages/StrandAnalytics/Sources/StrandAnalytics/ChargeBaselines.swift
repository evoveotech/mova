import Foundation
import WhoopStore

// ChargeBaselines.swift — which nights the Charge baselines are folded from (#2525, method-aware).
//
// Charge scores a night against personal baselines for HRV, resting HR, respiration and skin
// temperature. Two rules decide which nights a baseline may fold:
//
//   - Only nights inside a fixed calendar window (`windowDays`, counted back from the anchor day)
//     count. The window is the scan window's own 21 days, so a wearer with no history folds exactly
//     the nights the 21-day pass always folded, and a full-history repair pass folds the same 21.
//
//   - A baseline folds ONE measurement method only. Vendor-imported nightly values (a WHOOP export's
//     HRV/RHR/resp figures) and MOVA's own computed values (whole-night RMSSD from raw R-R, nightly
//     resting HR, RSA-derived respiration) are DIFFERENT measurement methods on different scales —
//     and two MOVA methods differ too when a different sensor supplied the stream (strap R-R vs
//     watch R-R). Folding them together silently re-baselines the wearer: a WHOOP-exported HRV
//     ~65–121 ms next to a MOVA whole-night RMSSD ~20–46 ms made every own night read ~3–5 σ low,
//     producing Charge ≈ 0 (the seeded-baseline collapse this file fixes). #459 named the same
//     failure across brands; the fix here is stronger: isolation is per METHOD, so it also holds
//     within a brand (vendor import vs strap own nights) and across alternating devices.
//
//   Cold start is no longer served by seeding from incompatible methods: `Baselines.applyPrior`
//   anchors the first `minNightsSeed` nights to the MOVA-method population prior, so the
//   first own night already scores provisionally and the personal baseline takes over progressively.
//
// Pure and database-free; the engine feeds it this pass's fresh values, the dashboard the stored
// rows. Byte-identical twin of the Kotlin `ChargeBaselines`.
public enum ChargeBaselines {

    /// Calendar days of nightly history a Charge baseline reads, counted back from the anchor day and
    /// including it. Deliberately the default scan window (`analyzeRecent(maxDays: 21)`), so the own
    /// nights a baseline reads are the ones the pass has just scored.
    public static let windowDays: Int = 21

    /// One metric's nightly history for ONE measurement-method tag, oldest first, ready for
    /// `Baselines.foldHistory(_:dayKeys:cfg:baselineEpoch:)` (optionally wrapped in
    /// `Baselines.applyPrior`), plus the counts the diagnostic line reports.
    public struct History: Equatable, Sendable {
        /// `yyyy-MM-dd` keys, ascending, parallel to `values`.
        public let dayKeys: [String]
        /// The nightly values; nil is a night that exists but carried no value (skip-and-hold).
        public let values: [Double?]
        /// Kept for shape compatibility: always false — an imported vendor night never joins an
        /// own-method fold (see the file header; the seeding merge was the contamination vector).
        public let seededByImport: Bool
        /// Valid own nights on or after the epoch inside the window.
        public let ownValidNights: Int
        /// Imported vendor nights seen in the window — diagnostic only; they are never folded
        /// (see `seededByImport`).
        public let importedNights: Int
        /// The measurement-method tag these nights were folded under
        /// (`Baselines.measurementMethodBucket`).
        public var tag: String

        public init(dayKeys: [String], values: [Double?], seededByImport: Bool,
                    ownValidNights: Int, importedNights: Int, tag: String = "") {
            self.dayKeys = dayKeys
            self.values = values
            self.seededByImport = seededByImport
            self.ownValidNights = ownValidNights
            self.importedNights = importedNights
            self.tag = tag
        }
    }

    /// Group one metric's own nights into per-method histories (#2525 + method isolation).
    ///
    /// - Parameters:
    ///   - own: MOVA-computed nights as `(day, value, tag)`; `tag` is the night's measurement-method
    ///     bucket (`Baselines.measurementMethodBucket` of the day's resolved owner). A repeated day
    ///     keeps its last value; a repeated (day, tag) pair likewise.
    ///   - anchorDay: the `yyyy-MM-dd` day the window ends on (the scoring pass's local today).
    ///   - cfg: the metric's baseline configuration, used to count the valid nights exactly as the
    ///     fold will.
    ///   - baselineEpoch: the epoch (seconds) the caller's fold will drop earlier nights by (the
    ///     manual recalibration epoch). Nights before it do not count toward `ownValidNights`,
    ///     because the fold will not use them.
    ///   - windowDays: see `windowDays`.
    ///
    /// - Returns: a `History` per tag that holds at least one in-window day (a nil value still
    ///   registers the day as a missing night, exactly as a sparse history did before).
    ///
    /// Days are filtered with pure civil-day arithmetic (no time zone), keeping only days on or
    /// before the anchor and fewer than `windowDays` days before it. An unparseable key is dropped;
    /// an unparseable anchor yields an empty map. Kotlin twin: `ChargeBaselines.ownHistories`.
    public static func ownHistories(own: [(day: String, value: Double?, tag: String)],
                                    anchorDay: String,
                                    cfg: MetricCfg,
                                    baselineEpoch: Double,
                                    windowDays: Int = ChargeBaselines.windowDays) -> [String: History] {
        var byTag: [String: [(day: String, value: Double?)]] = [:]
        for night in own { byTag[night.tag, default: []].append((day: night.day, value: night.value)) }

        var out: [String: History] = [:]
        for (tag, nights) in byTag {
            var h = history(imported: [], own: nights, anchorDay: anchorDay, cfg: cfg,
                            baselineEpoch: baselineEpoch, windowDays: windowDays)
            guard !h.dayKeys.isEmpty else { continue }
            h.tag = tag
            out[tag] = h
        }
        return out
    }

    /// One metric's history for ONE measurement-method fold, oldest first — the single-tag builder
    /// `ownHistories` delegates to once the nights are grouped.
    ///
    /// - Parameters:
    ///   - imported: imported vendor nights as `(day, value)`. Under method isolation imported rows
    ///     are a DIFFERENT measurement method and never join this fold — they are counted in
    ///     `importedNights` for the diagnostic only. The parameter remains because the declared
    ///     signature predates method isolation; callers that still hold imported rows pass them and
    ///     they are deliberately not folded.
    ///   - own: MOVA-computed nights, same shape. A repeated day keeps its last value.
    ///   - anchorDay: the `yyyy-MM-dd` day the window ends on (the scoring pass's local today).
    ///   - cfg: the metric's baseline configuration, used to count the valid own nights exactly as
    ///     the fold will.
    ///   - baselineEpoch: the epoch (seconds) the caller's fold will drop earlier nights by: the
    ///     manual recalibration epoch. Own nights before it do not count, because the fold will not
    ///     use them.
    ///   - windowDays: see `windowDays`.
    ///   - handoffNights: retained for signature compatibility — there is no longer a handoff,
    ///     because imported nights never take part.
    ///
    /// Days are filtered with pure civil-day arithmetic (no time zone), keeping only days on or
    /// before the anchor and fewer than `windowDays` days before it. An unparseable key is dropped;
    /// an unparseable anchor yields an empty history, so a caller can only ever under-state a
    /// baseline, never read one from nights it cannot place. Kotlin twin: `ChargeBaselines.history`.
    public static func history(imported: [(day: String, value: Double?)],
                               own: [(day: String, value: Double?)],
                               anchorDay: String,
                               cfg: MetricCfg,
                               baselineEpoch: Double,
                               windowDays: Int = ChargeBaselines.windowDays,
                               handoffNights: Int = Baselines.minNightsTrust) -> History {
        let empty = History(dayKeys: [], values: [], seededByImport: false, ownValidNights: 0,
                            importedNights: 0)
        guard windowDays > 0, let anchor = Baselines.isoEpochDay(anchorDay) else { return empty }
        let inWindow: (String) -> Bool = { day in
            guard let d = Baselines.isoEpochDay(day) else { return false }
            return d <= anchor && anchor - d < windowDays
        }

        var ownByDay: [String: Double?] = [:]
        for night in own where inWindow(night.day) { ownByDay[night.day] = night.value }
        let ownKeys = ownByDay.keys.sorted()
        let ownValues = ownKeys.map { ownByDay[$0]! }
        let ownValid = Baselines.foldHistory(ownValues, dayKeys: ownKeys, cfg: cfg,
                                             baselineEpoch: baselineEpoch).nValid

        var importedCount = 0
        for night in imported where inWindow(night.day) { importedCount += 1 }

        return History(dayKeys: ownKeys, values: ownValues, seededByImport: false,
                       ownValidNights: ownValid, importedNights: importedCount)
    }

    /// The Charge baselines the dashboard reads, resolved from the stored daily rows with the same
    /// method-isolated rule the engine's pass-2 fold applies, so the "What shaped it" rows, the
    /// calibration count and the confidence tier describe the baseline the Charge headline was
    /// scored against.
    public struct Resolved: Equatable, Sendable {
        public let hrvHistory: History
        public let restingHRHistory: History
        public let respHistory: History
        public let hrv: BaselineState
        public let restingHR: BaselineState
        public let resp: BaselineState
        /// The measurement-method tag these baselines were folded for.
        public let tag: String

        public init(hrvHistory: History, restingHRHistory: History, respHistory: History,
                    hrv: BaselineState, restingHR: BaselineState, resp: BaselineState,
                    tag: String = "") {
            self.hrvHistory = hrvHistory
            self.restingHRHistory = restingHRHistory
            self.respHistory = respHistory
            self.hrv = hrv
            self.restingHR = restingHR
            self.resp = resp
            self.tag = tag
        }
    }

    /// Resolve HRV, resting-HR and respiration baselines for ONE measurement-method tag from stored
    /// rows: `own` are the MOVA-computed ("-mova") rows and `sourceByDay` maps a stored day to the
    /// SOURCE id that measured it (the scoring pass's resolved day owner, persisted in
    /// `scoreInputProvenance`); a day without a known source falls back to `defaultTag`
    /// (the strap's method bucket). Imported vendor rows are no longer an input at all —
    /// they are a different measurement method and can never share this fold.
    ///
    /// - Parameter forTag: the tag to resolve for — pass the tag of the day the surface is
    ///   displaying. Nil resolves the tag of the newest in-window own night, so a surface that
    ///   simply wants "today's baseline" gets the method that measured it.
    ///   Kotlin twin: `ChargeBaselines.resolveMethod`.
    public static func resolveMethod(own: [DailyMetric], sourceByDay: [String: String],
                                     defaultTag: String,
                                     forTag: String? = nil, anchorDay: String,
                                     hrvEpoch: Double, recoveryEpoch: Double) -> Resolved {
        let tagOf: (String) -> String = {
            sourceByDay[$0].map(Baselines.measurementMethodBucket) ?? defaultTag
        }
        let hrvHistories = ownHistories(own: own.map { (day: $0.day, value: $0.avgHrv, tag: tagOf($0.day)) },
                                        anchorDay: anchorDay, cfg: Baselines.hrvCfg,
                                        baselineEpoch: hrvEpoch)
        let rhrHistories = ownHistories(own: own.map { (day: $0.day, value: $0.restingHr.map(Double.init), tag: tagOf($0.day)) },
                                        anchorDay: anchorDay, cfg: Baselines.restingHRCfg,
                                        baselineEpoch: recoveryEpoch)
        let respHistories = ownHistories(own: own.map { (day: $0.day, value: $0.respRateBpm, tag: tagOf($0.day)) },
                                         anchorDay: anchorDay, cfg: Baselines.respCfg,
                                         baselineEpoch: recoveryEpoch)
        // The tag to resolve: the caller's pick, else the tag owning the newest in-window own night,
        // else the default (a no-history install still returns a prior-anchored Resolved). A day can sit
        // in two folds when the input carries it under two tags; the smallest tag name tie-breaks so both
        // platforms pick identically (Dictionary/HashMap order is not a contract).
        let newestDay = hrvHistories.values.flatMap { $0.dayKeys }.max()
        let newestTag = newestDay.flatMap { d in
            hrvHistories.keys.filter { hrvHistories[$0]!.dayKeys.contains(d) }.sorted().first
        }
        let tag = forTag ?? newestTag ?? defaultTag
        let hrvH = pick(hrvHistories, tag: tag), rhrH = pick(rhrHistories, tag: tag),
            respH = pick(respHistories, tag: tag)
        return Resolved(
            hrvHistory: hrvH, restingHRHistory: rhrH, respHistory: respH,
            hrv: Baselines.applyPrior(
                Baselines.foldHistory(hrvH.values, dayKeys: hrvH.dayKeys, cfg: Baselines.hrvCfg,
                                      baselineEpoch: hrvEpoch),
                prior: Baselines.metricPriors["hrv"]),
            restingHR: Baselines.applyPrior(
                Baselines.foldHistory(rhrH.values, dayKeys: rhrH.dayKeys, cfg: Baselines.restingHRCfg,
                                      baselineEpoch: recoveryEpoch),
                prior: Baselines.metricPriors["resting_hr"]),
            resp: Baselines.applyPrior(
                Baselines.foldHistory(respH.values, dayKeys: respH.dayKeys, cfg: Baselines.respCfg,
                                      baselineEpoch: recoveryEpoch),
                prior: Baselines.metricPriors["resp"]),
            tag: tag)
    }

    /// The method's fold for `tag`, or an empty one so a tag with no in-window own nights still
    /// resolves a prior-anchored fold. Kotlin twin: `ChargeBaselines.pick`.
    static func pick(_ histories: [String: History], tag: String) -> History {
        histories[tag] ?? History(dayKeys: [], values: [], seededByImport: false,
                                  ownValidNights: 0, importedNights: 0, tag: tag)
    }

    /// Signature-stable companion of `resolveMethod` for callers that carry no per-day provenance:
    /// folds every own night under one method tag. `imported` is accepted for source compatibility
    /// and is never folded — vendor rows are a different measurement method. Kotlin twin:
    /// `ChargeBaselines.resolve`.
    public static func resolve(imported: [DailyMetric], own: [DailyMetric], anchorDay: String,
                               hrvEpoch: Double, recoveryEpoch: Double) -> Resolved {
        resolveMethod(own: own, sourceByDay: [:], defaultTag: "", forTag: nil,
                      anchorDay: anchorDay, hrvEpoch: hrvEpoch, recoveryEpoch: recoveryEpoch)
    }

    /// The Recovery-diagnostics line naming what each Charge baseline was folded from this pass. Per
    /// metric, `own/N` means the own nights alone, N of them valid; `seed/N+M` means N valid own
    /// nights still seeded by M imported nights (no longer reachable — method isolation never seeds —
    /// but kept so the line stays byte-identical across platforms). Kotlin twin:
    /// `ChargeBaselines.logLine`, byte-identical.
    public static func logLine(anchorDay: String, hrv: History, restingHR: History, resp: History,
                               skin: History, windowDays: Int = ChargeBaselines.windowDays) -> String {
        let part: (History) -> String = { h in
            h.seededByImport ? "seed/\(h.ownValidNights)+\(h.importedNights)" : "own/\(h.ownValidNights)"
        }
        return "charge baseline anchor=\(anchorDay) window=\(windowDays)d hrv=\(part(hrv)) " +
            "rhr=\(part(restingHR)) resp=\(part(resp)) skin=\(part(skin))"
    }
}
