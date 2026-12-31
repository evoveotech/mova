import Foundation

// WatchRecovery.swift — recovery/Charge from Apple Watch DAILY aggregates.
//
// The honesty-critical piece of "Apple Watch as a device". A WHOOP strap gives us
// dense overnight RR intervals, so RecoveryScorer runs off raw-derived nightly RMSSD.
// The Apple Watch does NOT. It gives a handful of HRV SDNN readings a day plus a
// resting HR, both as daily aggregates. So watch recovery is a genuinely lower-density
// computation.
//
// We do NOT invent a new formula. Recovery is HRV-and-RHR-vs-personal-baseline, and
// because every term is relative to the person's OWN baseline, the metric scale cancels
// out: SDNN-vs-SDNN-baseline behaves like RMSSD-vs-RMSSD-baseline. So we build SDNN and
// RHR baselines through the existing `Baselines` machinery and feed them straight into
// the SAME `RecoveryScorer.recovery(...)` the strap uses. Watch recovery and strap
// recovery therefore land on the same 0-100 scale and read against the same bands.
//
// What we drop vs the strap path: the respiration, sleep-performance and skin-temp terms
// are not supplied here (the watch's daily aggregate doesn't carry them in the same shape),
// so RecoveryScorer renormalises the remaining HRV + RHR weights. The HRV term stays the
// dominant driver either way.
//
// The hard honesty rule: we return nil recovery + `.calibrating` when today's SDNN is
// missing, OR the baseline has nothing honest to anchor on — a fold with personal nights
// (`usable`) or the population prior (`priorAnchored`) both satisfy `scoreable`; only an
// unanchored empty fold does not. We NEVER fabricate a number to fill a sparse week. The
// population prior covers the first `minNightsSeed` nights provisionally and the personal
// baseline takes over from there. Confidence comes straight from the existing
// `ScoreConfidence.charge(recovery:hrvBaseline:)`, so the watch "calibrating → building →
// solid" arc is the same one the strap uses (a prior-anchored score reports `.calibrating`).
public enum WatchRecovery {

    /// Minimum PERSONAL nights before a watch score reports past `.calibrating` — a deliberately
    /// higher bar than the strap lane's seed (`Baselines.minNightsSeed` = 4), because watch SDNN
    /// history is sparser and noisier. Scoring itself is honest from night 1 through the population
    /// prior; this floors the CONFIDENCE, not the score.
    public static let minBaselineNights = 7

    /// Result of a watch-recovery computation: the score (nil while calibrating) and its
    /// confidence tier. Same shape the strap path carries onto a DailyMetric.
    public struct Result: Equatable, Sendable {
        /// Recovery in [0, 100], or nil when we can't honestly score yet (calibrating).
        public let recovery: Double?
        /// Per-score confidence, driven by the real SDNN-baseline density (not a hardcoded label).
        public let confidence: ScoreConfidence

        public init(recovery: Double?, confidence: ScoreConfidence) {
            self.recovery = recovery
            self.confidence = confidence
        }
    }

    /// Compute recovery/Charge from the watch's daily SDNN + resting HR vs the person's own baseline.
    ///
    /// - Parameters:
    ///   - todaySDNN: today's HRV SDNN reading (ms), or nil if the watch logged none.
    ///   - todayRHR:  today's resting HR (bpm), or nil to drop the RHR term. The term is also
    ///     dropped when `rhrHistory` has not yet produced a usable RHR baseline.
    ///   - sdnnHistory: ordered nightly SDNN values (oldest → newest), the baseline input.
    ///   - rhrHistory:  ordered nightly resting-HR values (oldest → newest).
    /// - Returns: a `Result` with recovery in [0,100] and a confidence tier, or nil recovery +
    ///   `.calibrating` when today's SDNN is missing or the baseline has no anchor at all.
    public static func compute(todaySDNN: Double?, todayRHR: Int?,
                               sdnnHistory: [Double], rhrHistory: [Double]) -> Result {
        // Build both baselines through the production model (Winsorized EWMA + cold-start gating),
        // exactly as the strap path does. SDNN feeds the HRV config; resting HR feeds the RHR config.
        // The population prior anchors the fold while the watch's sparse history is below
        // `minNightsSeed`, so a first watch night already scores provisionally — matching the strap
        // path's prior-anchored cold start rather than returning nothing for days. SDNN is a
        // DIFFERENT measurement method than whole-night RMSSD, so it anchors on its own prior entry.
        let hrvBase = Baselines.applyPrior(
            Baselines.foldHistory(sdnnHistory.map { Optional($0) }, cfg: Baselines.hrvCfg),
            prior: Baselines.metricPriors["hrv_sdnn"])
        let rhrBase = Baselines.applyPrior(
            Baselines.foldHistory(rhrHistory.map { Optional($0) }, cfg: Baselines.restingHRCfg),
            prior: Baselines.metricPriors["resting_hr"])

        // Confidence is the SAME helper the strap Charge uses, so the calibrating → building → solid
        // arc matches — floored at `minBaselineNights`: watch SDNN holds calibrating longer than the
        // strap's own seed, so a provisional (or thin-personal) score still reports calibrating until
        // enough personal nights back it.
        let conf = hrvBase.nValid >= minBaselineNights
            ? ScoreConfidence.charge(recovery: todaySDNN, hrvBaseline: hrvBase)
            : .calibrating

        // Honesty gate: no number unless we have today's SDNN and a baseline that can honestly
        // anchor a score — personal nights (usable) or the population prior (priorAnchored).
        guard let sdnn = todaySDNN, hrvBase.scoreable else {
            return Result(recovery: nil, confidence: .calibrating)
        }

        // Reuse the canonical Charge engine. Drop the resp / sleep / skin-temp terms (the watch
        // daily aggregate doesn't carry them here) — RecoveryScorer renormalises to HRV + RHR.
        // RHR is optional: the term needs BOTH today's reading AND a scoreable RHR baseline
        // (personal or prior-anchored); without one we fall back to the documented HRV-only path,
        // exactly as when today's reading is missing.
        let recovery = RecoveryScorer.recovery(
            hrv: sdnn,
            rhr: todayRHR.map(Double.init) ?? rhrBase.baseline,   // missing RHR → at-baseline (z≈0, neutral term)
            resp: nil,
            hrvBaseline: hrvBase,
            rhrBaseline: (todayRHR != nil && rhrBase.scoreable) ? rhrBase : nil,
            respBaseline: nil,
            sleepPerf: nil
        )

        // RecoveryScorer only returns nil on a cold-start HRV baseline, which we already gated above;
        // but stay honest if it ever does — never coerce a nil into a number.
        guard let recovery else {
            return Result(recovery: nil, confidence: .calibrating)
        }
        return Result(recovery: recovery, confidence: conf)
    }
}
