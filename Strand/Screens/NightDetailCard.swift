import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore

// MARK: - Night detail (#today-hosted-cards)
//
// The Sleep tab's "Night detail" metric grid, extracted into a standalone view so it can ALSO be hosted
// in the Today tab. Both the Sleep tab and the Today host render THIS view from the SAME `SleepModel`, so
// the daily history / sparkline / typical caption can never diverge between the two surfaces
// (the parity contract). The card body + its `pctValue` / `rrValue` / `vsTypical` / `debtCaption` /
// `debtColor` / `spark` helpers are a verbatim lift of the former `SleepView.metricGrid` (and the helpers
// only it used); the seven series are computed once in `SleepModel.build` and read here.

/// The "Night detail" card. A grid of UNIFORM fixed-height StatTiles (Rest, Efficiency, Consistency,
/// Hours vs Needed, Restorative, Respiratory, Sleep Debt), each with its sparkline + typical caption,
/// rendered from the shared [SleepModel].
struct NightDetailCard: View {
    let model: SleepModel
    // Explicit at each host: nil means the selected night has no decoded stages.
    let night: Night?
    @EnvironmentObject var repo: Repository
    #if os(iOS)
    var isNewest = true
    /// On where each reading may open its own page.
    var links = false
    #endif

    private let tileColumns = [GridItem(.adaptive(minimum: 168), spacing: MovaMetrics.gap)]

    var body: some View {
        #if os(iOS)
        VStack(alignment: .leading, spacing: MovaMetrics.space6) {
            SleepOvernight(night: night ?? model.night, respiratory: model.respiratory, isNewest: isNewest, links: links)
            SleepQuality(model: model)
        }
        #else
        // Daily history for sparklines and typical means. Efficiency's value follows the displayed night.
        // All seven series are computed ONCE in the model build (each is a full pass over
        // repo.days/repo.sleeps) — here we only read the memoized results.
        let perf  = model.performance
        let eff   = model.efficiency
        let cons  = model.consistency
        let need  = model.hoursVsNeeded
        let rest  = model.restorative
        let resp  = model.respiratory
        let debt  = model.sleepDebt

        VStack(alignment: .leading, spacing: MovaMetrics.gap) {
            SectionHeader("Night detail", overline: "Metrics")

            if !NeoDesign.enabled {
                // Classic design only: Sleep Debt leads as the actionable summary at full width;
                // the Neo grid keeps every peer metric uniform.
                StatTile(
                    label: "Sleep Debt",
                    value: debt.latest.map { durationText($0) } ?? "—",
                    caption: nightDetailDebtCaption(debt.latest, fromWhoop: model.sleepDebtFromWhoop),
                    accent: nightDetailDebtColor(debt.latest),
                    sparkline: spark(debt.series),
                    sparkColor: StrandPalette.metricRose,
                    accessory: { MetricExplanationAction(metric: .sleepDebt,
                        context: sleepTileExplanation(latest: debt.latest, latestDay: debt.latestDay, unit: "min")) })
                    .frame(maxWidth: .infinity)
            }

            LazyVGrid(columns: tileColumns, alignment: .leading, spacing: MovaMetrics.gap) {

                StatTile(
                    label: "Rest",
                    value: pctValue(perf.latest),
                    caption: tileCaption(latestDay: perf.latestDay, latest: perf.latest,
                                         typical: perf.typical, suffix: "%"),
                    accent: perf.latest.map { StrandPalette.recoveryColor($0) } ?? StrandPalette.textPrimary,
                    sparkline: spark(perf.series),
                    sparkColor: StrandPalette.restColor,
                    accessory: { MetricExplanationAction(metric: .restScore,
                        context: sleepTileExplanation(latest: perf.latest, latestDay: perf.latestDay, unit: "%")) })

                StatTile(
                    label: "Efficiency",
                    value: pctValue(night?.efficiencyPct(days: repo.days)),
                    caption: tileCaption(latestDay: eff.latestDay, latest: eff.latest,
                                         typical: eff.typical, suffix: "%"),
                    accent: StrandPalette.statusPositive,
                    sparkline: spark(eff.series),
                    sparkColor: StrandPalette.statusPositive,
                    accessory: { MetricExplanationAction(metric: .sleepEfficiency,
                        context: sleepTileExplanation(latest: eff.latest, latestDay: eff.latestDay, unit: "%")) })

                StatTile(
                    label: "Consistency",
                    value: pctValue(cons.latest),
                    caption: tileCaption(latestDay: cons.latestDay, latest: cons.latest,
                                         typical: cons.typical, suffix: "%"),
                    accent: cons.latest.map { StrandPalette.recoveryColor($0) } ?? StrandPalette.textPrimary,
                    sparkline: spark(cons.series),
                    sparkColor: StrandPalette.metricCyan,
                    accessory: { MetricExplanationAction(metric: .sleepConsistency,
                        context: {
                            var c = sleepTileExplanation(latest: cons.latest, latestDay: cons.latestDay, unit: "%")
                            c.limitation = String(localized: "This detail chart uses changes in sleep duration across up to 14 daily records. The sleep overview can use a separate score based on sleep timing.")
                            return c
                        }()) })

                StatTile(
                    label: "Hours vs Needed",
                    value: pctValue(need.latest),
                    caption: tileCaption(latestDay: need.latestDay, latest: need.latest,
                                         typical: need.typical, suffix: "%"),
                    accent: need.latest.map { StrandPalette.recoveryColor(min(100, $0)) } ?? StrandPalette.textPrimary,
                    sparkline: spark(need.series),
                    sparkColor: StrandPalette.restColor,
                    accessory: { MetricExplanationAction(metric: .sleepNeedCoverage,
                        context: sleepTileExplanation(latest: need.latest, latestDay: need.latestDay, unit: "%")) })

                StatTile(
                    label: "Restorative",
                    value: pctValue(rest.latest),
                    caption: tileCaption(latestDay: rest.latestDay, latest: rest.latest,
                                         typical: rest.typical, suffix: "%"),
                    accent: StrandPalette.sleepREM,
                    sparkline: spark(rest.series),
                    sparkColor: StrandPalette.sleepREM,
                    accessory: { MetricExplanationAction(metric: .restorativeSleepShare,
                        context: sleepTileExplanation(latest: rest.latest, latestDay: rest.latestDay, unit: "%")) })

                StatTile(
                    label: "Respiratory",
                    value: rrValue(resp.latest),
                    caption: tileCaption(latestDay: resp.latestDay, latest: resp.latest,
                                         typical: resp.typical, suffix: " rpm", decimals: 1),
                    accent: StrandPalette.metricPurple,
                    sparkline: spark(resp.series),
                    sparkColor: StrandPalette.metricPurple,
                    accessory: { MetricExplanationAction(metric: .respiratoryRate,
                        context: sleepTileExplanation(latest: resp.latest, latestDay: resp.latestDay, unit: "rpm", decimals: 1)) })

                StatTile(
                    label: "Sleep Debt",
                    value: debt.latest.map { durationText($0) } ?? "—",
                    caption: nightDetailDebtCaption(debt.latest, fromWhoop: model.sleepDebtFromWhoop),
                    accent: nightDetailDebtColor(debt.latest),
                    sparkline: spark(debt.series),
                    sparkColor: StrandPalette.metricRose,
                    accessory: { MetricExplanationAction(metric: .sleepDebt,
                        context: sleepTileExplanation(latest: debt.latest, latestDay: debt.latestDay, unit: "min")) })
            }
        }
        #endif
    }

    // MARK: - Tile formatting (verbatim lift of the metricGrid-only SleepView helpers)

    /// The ⓘ context for a Night-detail tile (FR-003 twin of the Android `SleepMetricDetailSheet`
    /// header action): the tile's own reading, its day and unit — never the typical/mean.
    private func sleepTileExplanation(latest: Double?, latestDay: String?, unit: String,
                                      decimals: Int = 0) -> MetricExplanationContext {
        vitalDetailExplanation(
            value: latest.map { decimals == 0 ? "\(Int($0.rounded()))" : String(format: "%.\(decimals)f", $0) },
            period: latestDay,
            unit: unit)
    }

    private func pctValue(_ v: Double?) -> String {
        v.map { "\(Int($0.rounded()))%" } ?? "—"
    }

    private func rrValue(_ v: Double?) -> String {
        v.map { String(format: "%.1f", $0) } ?? "—"
    }

    /// #1946: a carried prior-day value is stamped "Carried · <date>" instead of "vs typical", so it
    /// is never passed off as tonight's read. Falls through to `vsTypical` when the value is today's
    /// own (or there is no value).
    private func tileCaption(latestDay: String?, latest: Double?, typical: Double?,
                             suffix: String, decimals: Int = 0) -> String {
        if let carried = SleepModel.carriedMetricCaption(latestDay: latestDay, latest: latest) {
            return carried
        }
        return vsTypical(latest, typical, suffix: suffix, decimals: decimals)
    }

    /// "+12% vs typical" / "−0.4 rpm vs typical" — the latest-vs-mean caption every tile carries.
    private func vsTypical(_ latest: Double?, _ typical: Double?, suffix: String, decimals: Int = 0) -> String {
        guard let latest, let typical, typical != 0 else { return String(localized: "vs typical - ") }
        let diff = latest - typical
        let sign = diff >= 0 ? "+" : "−"
        let mag = abs(diff)
        let num = decimals == 0 ? "\(Int(mag.rounded()))" : String(format: "%.\(decimals)f", mag)
        return String(localized: "\(sign)\(num)\(suffix) vs typical")
    }

    /// A sparkline needs at least two points; otherwise return nil so the tile stays clean.
    private func spark(_ series: [Double]) -> [Double]? {
        let tail = Array(series.suffix(30))
        return tail.count > 1 ? tail : nil
    }

    /// Minutes → "Xm" / "Yh Zm" (verbatim of `SleepView.durationText`). Kept local to the card so it
    /// renders identically whether hosted in Today or shown in the Sleep tab.
    private func durationText(_ minutes: Double) -> String {
        let m = Swift.max(0, Int(minutes.rounded()))
        if m < 60 { return String(localized: "\(m)m") }
        return String(localized: "\(m / 60)h \(m % 60)m")
    }
}

func nightDetailDebtCaption(_ debt: Double?, fromWhoop: Bool = false) -> String {
    guard let debt else { return String(localized: "vs need") }
    // WHOOP's exported figure for the night, shown verbatim: say so, because the debt ledger on the same tab
    // is always MOVA's own and the two can differ.
    if fromWhoop { return String(localized: "From WHOOP") }
    return debt < SleepDebt.onTargetBandMin ? String(localized: "On target") : String(localized: "Below need")
}

func nightDetailDebtColor(_ debt: Double?) -> Color {
    guard let debt else { return StrandPalette.textPrimary }
    switch debt {
    case ..<SleepDebt.onTargetBandMin: return StrandPalette.statusPositive
    case ..<60: return StrandPalette.statusWarning
    default: return StrandPalette.statusCritical
    }
}
