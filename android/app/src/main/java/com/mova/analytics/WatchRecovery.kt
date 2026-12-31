package com.mova.analytics

/**
 * Recovery/Charge from DAILY aggregates (Apple Watch / Health Connect / an Oura/Fitbit/Garmin export).
 * Kotlin twin of the Swift `WatchRecovery`.
 *
 * A WHOOP strap gives dense overnight R-R intervals, so RecoveryScorer runs off raw-derived nightly RMSSD.
 * A daily-aggregate source does NOT: it gives a daily HRV (SDNN-ish) reading plus a resting HR. So this is
 * a genuinely lower-density computation.
 *
 * We do NOT invent a new formula. Recovery is HRV-and-RHR-vs-personal-baseline, and because every term is
 * relative to the person's OWN baseline, the metric scale cancels out: SDNN-vs-SDNN-baseline behaves like
 * RMSSD-vs-RMSSD-baseline. So we build HRV and RHR baselines through the existing [Baselines] machinery and
 * feed them straight into the SAME [RecoveryScorer.recovery] the strap uses. Source-only recovery and strap
 * recovery therefore land on the same 0-100 scale and read against the same bands.
 *
 * What we drop vs the strap path: the respiration, sleep-performance and skin-temp terms are not supplied
 * here, so RecoveryScorer renormalises the remaining HRV + RHR weights. The HRV term stays dominant.
 *
 * Honesty rule: return null recovery + CALIBRATING when today's HRV is missing, OR the baseline has
 * nothing honest to anchor on — a fold with personal nights (`usable`) or the population prior
 * (`priorAnchored`) both satisfy `scoreable`; only an unanchored empty fold does not. The population
 * prior covers the first `Baselines.minNightsSeed` nights provisionally and the personal baseline takes
 * over from there. We NEVER fabricate a number to fill a sparse week. Confidence comes from the existing
 * [ScoreConfidence.forCharge] — a prior-anchored score reports CALIBRATING.
 */
object WatchRecovery {

    /**
     * Minimum PERSONAL nights before a watch score reports past CALIBRATING — a deliberately higher
     * bar than the strap lane's seed (`Baselines.minNightsSeed` = 4), because watch SDNN history is
     * sparser and noisier. Scoring itself is honest from night 1 through the population prior; this
     * floors the CONFIDENCE, not the score.
     */
    const val minBaselineNights: Int = 7

    /** Result: the score (null while calibrating) and its confidence tier. */
    data class Result(val recovery: Double?, val confidence: ScoreConfidence)

    /**
     * Compute recovery/Charge from a daily HRV + resting HR vs the person's own baseline.
     *
     * @param todayHrv today's HRV reading (ms), or null if the source logged none.
     * @param todayRhr today's resting HR (bpm), or null to drop the RHR term. The term is also dropped when
     *   [rhrHistory] has not yet produced a usable RHR baseline.
     * @param hrvHistory ordered nightly HRV values (oldest -> newest), the baseline input.
     * @param rhrHistory ordered nightly resting-HR values (oldest -> newest).
     */
    fun compute(
        todayHrv: Double?,
        todayRhr: Int?,
        hrvHistory: List<Double>,
        rhrHistory: List<Double>,
    ): Result {
        // Build both baselines through the production model (Winsorized EWMA + cold-start gating), exactly
        // as the strap path does. HRV feeds the HRV config; resting HR feeds the RHR config. The
        // population prior anchors the fold while the watch's sparse history is below minNightsSeed, so a
        // first watch night already scores provisionally — matching the strap path's prior-anchored cold
        // start rather than returning nothing for days.
        val hrvBase = Baselines.applyPrior(
            Baselines.foldHistory(hrvHistory, Baselines.hrvCfg),
            Baselines.metricPriors.getValue("hrv_sdnn"))
        val rhrBase = Baselines.applyPrior(
            Baselines.foldHistory(rhrHistory, Baselines.restingHRCfg),
            Baselines.metricPriors.getValue("resting_hr"))

        // Confidence is the SAME helper the strap Charge uses, so the calibrating -> building -> solid
        // arc matches — floored at minBaselineNights: watch SDNN holds calibrating longer than the
        // strap's own seed, so a provisional (or thin-personal) score still reports calibrating until
        // enough personal nights back it.
        val conf = if (hrvBase.nValid >= minBaselineNights) {
            ScoreConfidence.forCharge(todayHrv, hrvBase)
        } else {
            ScoreConfidence.CALIBRATING
        }

        // Honesty gate: no number unless we have today's HRV and a baseline that can honestly anchor a
        // score — personal nights (usable) or the population prior (priorAnchored). Any miss -> null
        // recovery + calibrating, never a fabricated value.
        if (todayHrv == null || !hrvBase.scoreable) {
            return Result(recovery = null, confidence = ScoreConfidence.CALIBRATING)
        }

        // Reuse the canonical Charge engine. Drop the resp / sleep / skin-temp terms (the daily aggregate
        // doesn't carry them here) -> RecoveryScorer renormalises to HRV + RHR. RHR is optional: the term
        // needs BOTH today's reading AND a scoreable RHR baseline (personal or prior-anchored); without
        // one we fall back to the documented HRV-only path, exactly as when today's reading is missing.
        val recovery = RecoveryScorer.recovery(
            hrv = todayHrv,
            rhr = todayRhr?.toDouble() ?: rhrBase.baseline,
            resp = null,
            hrvBaseline = hrvBase,
            rhrBaseline = if (todayRhr != null && rhrBase.scoreable) rhrBase else null,
            respBaseline = null,
            sleepPerf = null,
        ) ?: return Result(recovery = null, confidence = ScoreConfidence.CALIBRATING)

        return Result(recovery = recovery, confidence = conf)
    }
}
