package com.mova.analytics

import com.mova.data.DailyMetric

/*
 * ChargeBaselines.kt — which nights the Charge baselines are folded from (#2525, method-aware).
 *
 * Charge scores a night against personal baselines for HRV, resting HR, respiration and skin
 * temperature. Two rules decide which nights a baseline may fold:
 *
 *   - Only nights inside a fixed calendar window ([windowDays], counted back from the anchor day)
 *     count. The window is the scan window's own 21 days, so a wearer with no history folds exactly
 *     the nights the 21-day pass always folded, and a full-history repair pass folds the same 21.
 *
 *   - A baseline folds ONE measurement method only. Vendor-imported nightly values (a WHOOP export's
 *     HRV/RHR/resp figures) and MOVA's own computed values (whole-night RMSSD from raw R-R, nightly
 *     resting HR, RSA-derived respiration) are DIFFERENT measurement methods on different scales —
 *     and two MOVA methods differ too when a different sensor supplied the stream (strap R-R vs
 *     watch R-R). Folding them together silently re-baselines the wearer: a WHOOP-exported HRV
 *     ~65–121 ms next to a MOVA whole-night RMSSD ~20–46 ms made every own night read ~3–5 σ low,
 *     producing Charge ≈ 0 (the seeded-baseline collapse this file fixes). #459 named the same
 *     failure across brands; the fix here is stronger: isolation is per METHOD, so it also holds
 *     within a brand (vendor import vs strap own nights) and across alternating devices.
 *
 *   Cold start is no longer served by seeding from incompatible methods: `Baselines.applyPrior`
 *   anchors the first `minNightsSeed` nights to the MOVA-method population prior, so the
 *   first own night already scores provisionally and the personal baseline takes over progressively.
 *
 * Pure and Context-free; the engine feeds it this pass's fresh values, the dashboard the stored
 * rows. Byte-identical twin of the Swift `ChargeBaselines`.
 */
object ChargeBaselines {

    /**
     * Calendar days of nightly history a Charge baseline reads, counted back from the anchor day and
     * including it. Deliberately the default scan window (`analyzeRecent(maxDays = 21)`), so the own
     * nights a baseline reads are the ones the pass has just scored.
     */
    const val windowDays: Int = 21

    /**
     * One metric's nightly history for ONE measurement-method tag, oldest first, ready for
     * [Baselines.foldHistory] with day keys, plus the counts the diagnostic line reports.
     */
    data class History(
        /** `yyyy-MM-dd` keys, ascending, parallel to [values]. */
        val dayKeys: List<String>,
        /** The nightly values; null is a night that exists but carried no value (skip-and-hold). */
        val values: List<Double?>,
        /** Kept for shape compatibility: always false — an imported vendor night never joins an
         *  own-method fold (see the file header; the seeding merge was the contamination vector). */
        val seededByImport: Boolean,
        /** Valid own nights on or after the epoch inside the window. */
        val ownValidNights: Int,
        /** Imported vendor nights seen in the window — diagnostic only; they are never folded
         *  (see [seededByImport]). */
        val importedNights: Int,
        /** The measurement-method tag these nights were folded under
         *  ([Baselines.measurementMethodBucket]). */
        var tag: String = "",
    )

    /**
     * Group one metric's own nights into per-method histories (#2525 + method isolation).
     *
     * [own] are MOVA-computed nights as `Triple(day, value, tag)`; `tag` is the night's
     * measurement-method bucket ([Baselines.measurementMethodBucket] of the day's resolved owner).
     * A repeated day keeps its last value; a repeated (day, tag) pair likewise. [anchorDay] is the
     * `yyyy-MM-dd` day the window ends on (the scoring pass's local today). [cfg] counts the valid
     * nights exactly as the fold will. [baselineEpoch] is the epoch (seconds) the caller's fold will
     * drop earlier nights by (the manual recalibration epoch): nights before it do not count toward
     * `ownValidNights`, because the fold will not use them.
     *
     * Returns a [History] per tag that holds at least one in-window day (a null value still
     * registers the day as a missing night, exactly as a sparse history did before).
     *
     * Days are filtered with pure civil-day arithmetic (no time zone), keeping only days on or
     * before the anchor and fewer than [windowDays] days before it. An unparseable key is dropped;
     * an unparseable anchor yields an empty map. Swift twin: `ChargeBaselines.ownHistories`.
     */
    fun ownHistories(
        own: List<Triple<String, Double?, String>>,
        anchorDay: String,
        cfg: MetricCfg,
        baselineEpoch: Double,
        windowDays: Int = ChargeBaselines.windowDays,
    ): Map<String, History> {
        val byTag = HashMap<String, MutableList<Pair<String, Double?>>>()
        for ((day, value, tag) in own) {
            byTag.getOrPut(tag) { ArrayList() }.add(day to value)
        }

        val out = HashMap<String, History>()
        for ((tag, nights) in byTag) {
            val h = history(
                imported = emptyList(), own = nights, anchorDay = anchorDay, cfg = cfg,
                baselineEpoch = baselineEpoch, windowDays = windowDays,
            )
            if (h.dayKeys.isEmpty()) continue
            h.tag = tag
            out[tag] = h
        }
        return out
    }

    /**
     * One metric's history for ONE measurement-method fold, oldest first — the single-tag builder
     * [ownHistories] delegates to once the nights are grouped.
     *
     * [imported] are imported vendor nights as `(day, value)`. Under method isolation imported rows
     * are a DIFFERENT measurement method and never join this fold — they are counted in
     * `importedNights` for the diagnostic only. The parameter remains because the declared signature
     * predates method isolation; callers that still hold imported rows pass them and they are
     * deliberately not folded. [own] are MOVA-computed nights, same shape; a repeated day keeps its
     * last value. [anchorDay] is the `yyyy-MM-dd` day the window ends on (the scoring pass's local
     * today). [cfg] counts the valid own nights exactly as the fold will. [baselineEpoch] is the
     * epoch (seconds) the caller's fold will drop earlier nights by (the manual recalibration
     * epoch): own nights before it do not count, because the fold will not use them. [windowDays] —
     * see [windowDays]. [handoffNights] is retained for signature compatibility — there is no
     * longer a handoff, because imported nights never take part.
     *
     * Days are filtered with pure civil-day arithmetic (no time zone), keeping only days on or
     * before the anchor and fewer than [windowDays] days before it. An unparseable key is dropped;
     * an unparseable anchor yields an empty history, so a caller can only ever under-state a
     * baseline, never read one from nights it cannot place. Swift twin: `ChargeBaselines.history`.
     */
    fun history(
        imported: List<Pair<String, Double?>>,
        own: List<Pair<String, Double?>>,
        anchorDay: String,
        cfg: MetricCfg,
        baselineEpoch: Double,
        windowDays: Int = ChargeBaselines.windowDays,
        handoffNights: Int = Baselines.minNightsTrust,
    ): History {
        val empty = History(emptyList(), emptyList(), seededByImport = false, ownValidNights = 0,
                            importedNights = 0)
        if (windowDays <= 0) return empty
        val anchor = Baselines.isoEpochDay(anchorDay) ?: return empty
        val inWindow = { day: String ->
            val d = Baselines.isoEpochDay(day)
            d != null && d <= anchor && anchor - d < windowDays
        }

        val ownByDay = HashMap<String, Double?>()
        for ((day, value) in own) {
            if (inWindow(day)) ownByDay[day] = value
        }
        val ownKeys = ownByDay.keys.sorted()
        val ownValues = ownKeys.map { ownByDay.getValue(it) }
        val ownValid = Baselines.foldHistory(ownValues, ownKeys, cfg, baselineEpoch).nValid

        var importedCount = 0
        for ((day, _) in imported) {
            if (inWindow(day)) importedCount += 1
        }

        return History(ownKeys, ownValues, seededByImport = false,
                       ownValidNights = ownValid, importedNights = importedCount)
    }

    /**
     * The Charge baselines the dashboard reads, resolved from the stored daily rows with the same
     * method-isolated rule the engine's pass-2 fold applies, so the "What shaped it" rows, the
     * calibration count and the confidence tier describe the baseline the Charge headline was
     * scored against.
     */
    data class Resolved(
        val hrvHistory: History,
        val restingHRHistory: History,
        val respHistory: History,
        val hrv: BaselineState,
        val restingHR: BaselineState,
        val resp: BaselineState,
        /** The measurement-method tag these baselines were folded for. */
        val tag: String = "",
    )

    /**
     * Resolve HRV, resting-HR and respiration baselines for ONE measurement-method tag from stored
     * rows: [own] are the MOVA-computed ("-mova") rows and [sourceByDay] maps a stored day to the
     * SOURCE id that measured it (the scoring pass's resolved day owner, persisted in
     * `score_input_provenance`); a day without a known source falls back to [defaultTag]
     * (the strap's method bucket). Imported vendor rows are no longer an input at all —
     * they are a different measurement method and can never share this fold.
     *
     * [forTag] is the tag to resolve for — pass the tag of the day the surface is displaying.
     * Null resolves the tag of the newest in-window own night, so a surface that simply wants
     * "today's baseline" gets the method that measured it.
     * Swift twin: `ChargeBaselines.resolveMethod`.
     */
    fun resolveMethod(
        own: List<DailyMetric>,
        sourceByDay: Map<String, String>,
        defaultTag: String,
        forTag: String? = null,
        anchorDay: String,
        hrvEpoch: Double,
        recoveryEpoch: Double,
    ): Resolved {
        val tagOf = { day: String ->
            sourceByDay[day]?.let { Baselines.measurementMethodBucket(it) } ?: defaultTag
        }
        val hrvHistories = ownHistories(
            own.map { Triple(it.day, it.avgHrv, tagOf(it.day)) },
            anchorDay, Baselines.hrvCfg, hrvEpoch,
        )
        val rhrHistories = ownHistories(
            own.map { Triple(it.day, it.restingHr?.toDouble(), tagOf(it.day)) },
            anchorDay, Baselines.restingHRCfg, recoveryEpoch,
        )
        val respHistories = ownHistories(
            own.map { Triple(it.day, it.respRateBpm, tagOf(it.day)) },
            anchorDay, Baselines.respCfg, recoveryEpoch,
        )
        // The tag to resolve: the caller's pick, else the tag owning the newest in-window own night,
        // else the default (a no-history install still returns a prior-anchored Resolved). A day can sit
        // in two folds when the input carries it under two tags; the smallest tag name tie-breaks so both
        // platforms pick identically (Dictionary/HashMap order is not a contract).
        val newestDay = hrvHistories.values.flatMap { it.dayKeys }.maxOrNull()
        val newestTag = newestDay?.let { d ->
            hrvHistories.keys.filter { d in hrvHistories.getValue(it).dayKeys }.sorted().firstOrNull()
        }
        val tag = forTag ?: newestTag ?: defaultTag
        val hrvH = pick(hrvHistories, tag)
        val rhrH = pick(rhrHistories, tag)
        val respH = pick(respHistories, tag)
        return Resolved(
            hrvHistory = hrvH,
            restingHRHistory = rhrH,
            respHistory = respH,
            hrv = Baselines.applyPrior(
                Baselines.foldHistory(hrvH.values, hrvH.dayKeys, Baselines.hrvCfg, hrvEpoch),
                Baselines.metricPriors.getValue("hrv"),
            ),
            restingHR = Baselines.applyPrior(
                Baselines.foldHistory(rhrH.values, rhrH.dayKeys, Baselines.restingHRCfg,
                                      recoveryEpoch),
                Baselines.metricPriors.getValue("resting_hr"),
            ),
            resp = Baselines.applyPrior(
                Baselines.foldHistory(respH.values, respH.dayKeys, Baselines.respCfg,
                                      recoveryEpoch),
                Baselines.metricPriors.getValue("resp"),
            ),
            tag = tag,
        )
    }

    /** The method's fold for [tag], or an empty one so a tag with no in-window own nights still
     *  resolves a prior-anchored fold. Swift twin: `ChargeBaselines.pick`. */
    internal fun pick(histories: Map<String, History>, tag: String): History =
        histories[tag] ?: History(emptyList(), emptyList(), seededByImport = false,
                                  ownValidNights = 0, importedNights = 0, tag = tag)

    /**
     * Signature-stable companion of [resolveMethod] for callers that carry no per-day provenance:
     * folds every own night under one method tag. [imported] is accepted for source compatibility
     * and is never folded — vendor rows are a different measurement method. Swift twin:
     * `ChargeBaselines.resolve`.
     */
    fun resolve(
        imported: List<DailyMetric>,
        own: List<DailyMetric>,
        anchorDay: String,
        hrvEpoch: Double,
        recoveryEpoch: Double,
    ): Resolved = resolveMethod(
        own = own, sourceByDay = emptyMap(), defaultTag = "", forTag = null,
        anchorDay = anchorDay, hrvEpoch = hrvEpoch, recoveryEpoch = recoveryEpoch,
    )

    /**
     * The Recovery-diagnostics line naming what each Charge baseline was folded from this pass. Per
     * metric, `own/N` means the own nights alone, N of them valid; `seed/N+M` means N valid own
     * nights still seeded by M imported nights (no longer reachable — method isolation never seeds —
     * but kept so the line stays byte-identical across platforms). Swift twin:
     * `ChargeBaselines.logLine`, byte-identical.
     */
    fun logLine(
        anchorDay: String,
        hrv: History,
        restingHR: History,
        resp: History,
        skin: History,
        windowDays: Int = ChargeBaselines.windowDays,
    ): String {
        val part = { h: History ->
            if (h.seededByImport) "seed/${h.ownValidNights}+${h.importedNights}" else "own/${h.ownValidNights}"
        }
        return "charge baseline anchor=$anchorDay window=${windowDays}d hrv=${part(hrv)} " +
            "rhr=${part(restingHR)} resp=${part(resp)} skin=${part(skin)}"
    }
}
