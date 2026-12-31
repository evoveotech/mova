import SwiftUI
import StrandDesign
import StrandAnalytics

/// Kotlin twins: `DailyGuidanceCard.kt` `todayGuidance`/`observeGuidance`
/// (`DailyGuidanceSection`) and `DailyGuidanceCard`/`GuidanceAction`
/// (`DailyGuidanceCard` + the `GuidanceAction` stacks) — spec 019, ported for
/// spec 029.
///
/// The mount rule is Android's `guidanceAndActions`: the caller places this
/// after the navigation anchor section (recovery vitals, else hero) and the
/// card renders only for a real result — `nil` (evaluating, or a navigated
/// past day) and `.noMatch` show nothing.

/// Kotlin `daily_guidance_*` — one decision from the deterministic ruleset, an
/// evidence line naming the nights the decision leaned on, a limitation, and
/// an action link. Kotlin takes `onOpenSleep` + `onOpenReadiness`; the sleep
/// hop is a `TabRoute.sleep` push here (Today lives in a NavigationStack), so
/// only the readiness sheet hop is a closure.
struct DailyGuidanceCard: View {
    let result: DailyRecommendations.Result
    let onOpenReadiness: () -> Void

    var body: some View {
        switch result {
        case .noMatch:
            Text("No recommendation for today.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
        case .insufficient:
            Text("Not enough recent data for daily guidance")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
        case .sleepOpportunity(let night):
            // Kotlin `GuidanceAction` — InsightCard + secondary action button.
            VStack(alignment: .leading, spacing: MovaMetrics.space2) {
                InsightCard(
                    category: "Daily guidance",
                    status: "Consider allowing more time for sleep tonight.",
                    detail: "\(sleepEvidence(night))\n\(String(localized: "Both are estimates. One night can vary."))"
                )
                NavigationLink(value: TabRoute.sleep) {
                    Text("Open Sleep")
                }
                .buttonStyle(MovaButtonStyle(.secondary))
            }
        case .activityCheckIn(let night, let baselineStart, let baselineEnd, let hrv, let restingHr):
            let (hrvValue, hrvBaseline) = metricPair(hrv)
            let (rhrValue, rhrBaseline) = metricPair(restingHr)
            VStack(alignment: .leading, spacing: MovaMetrics.space2) {
                InsightCard(
                    category: "Daily guidance",
                    status: "Check how you feel before choosing today’s workout intensity.",
                    detail: "\(String(localized: "Night ending \(night.wakeDay) (WHOOP export) · Personal reference from \(baselineStart) to \(baselineEnd)\nHRV \(hrvValue) ms vs \(hrvBaseline) ms · Resting heart rate \(rhrValue) bpm vs \(rhrBaseline) bpm"))\n\(String(localized: "Wearable readings can vary. Consider how you feel and what you have planned."))"
                )
                MovaButton("Open Charge breakdown", kind: .secondary, action: onOpenReadiness)
            }
        }
    }

    /// Kotlin `R.string.daily_guidance_sleep_evidence` — the WHOOP-export
    /// provenance stays visible in the evidence line.
    private func sleepEvidence(_ night: DailyRecommendations.Night) -> String {
        String(localized: "Sleep ending \(night.wakeDay) · \(durationText(night.asleepMinutes ?? 0)) asleep · \(durationText(night.needMinutes ?? 0)) estimated sleep need (WHOOP export)")
    }

    /// Kotlin `SleepFormatting.durationText` — max(0, roundToInt) then "Nm" or
    /// "Nh Mm".
    private func durationText(_ minutes: Double) -> String {
        let m = max(0, Int(minutes.rounded(.toNearestOrAwayFromZero)))
        return m < 60 ? "\(m)m" : "\(m / 60)h \(m % 60)m"
    }

    /// Kotlin `MetricVsBaseline` — `(value.roundToInt(), baseline.roundToInt())`
    /// as display strings.
    private func metricPair(_ evidence: ReadinessEngine.Evidence) -> (String, String) {
        guard case .metric(let value, let baseline, _, _) = evidence else { return ("—", "—") }
        return ("\(Int(value.rounded(.toNearestOrAwayFromZero)))",
                "\(Int(baseline.rounded(.toNearestOrAwayFromZero)))")
    }
}

/// Kotlin `todayGuidance` + `observeGuidance` — a self-observing section that
/// reads `guidanceEvidence` and re-evaluates on the minute, the snapshot
/// revision and repository refreshes. `isToday` is the caller's
/// `displayedDay == logicalDay` gate (`selectedDayOffset == 0` on Today): off
/// today the card withholds, matching Kotlin publishing null.
struct DailyGuidanceSection: View {
    let isToday: Bool
    let onOpenReadiness: () -> Void

    @EnvironmentObject private var repo: Repository
    @State private var result: DailyRecommendations.Result? = nil
    @State private var snapshotRevision = 0

    /// `repo.refreshSeq` (store changes → Kotlin Room invalidation), the
    /// snapshot revision and the displayed-day gate all re-arm the pump.
    private var pumpKey: String {
        "\(repo.refreshSeq)-\(snapshotRevision)-\(isToday)"
    }

    var body: some View {
        // Kotlin mount gate: `guidance != null && guidance != NoMatch`.
        Group {
            // The pump's `.task` only fires once a view has appeared; an empty
            // Group never appears, so without this zero-size anchor the evaluation
            // loop never started and the card stayed nil forever.
            Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            if let result, result != .noMatch {
                DailyGuidanceCard(result: result, onOpenReadiness: onOpenReadiness)
            }
        }
        .onReceive(RecommendationSnapshot.revisionPublisher) { snapshotRevision = $0 }
        .task(id: pumpKey) {
            // Kotlin's loop: evaluate once, then re-run every clock minute
            // (`delay(60_000 - floorMod(nowMs, 60_000))`). Each tick re-reads
            // the cheap snapshot+store evidence and evaluates — same cadence;
            // a revision/refresh edge re-arms the task for an immediate pass.
            while !Task.isCancelled {
                let evidence = await repo.guidanceEvidence()
                if !evidence.hasSourceEvidence {
                    result = .insufficient
                } else {
                    let day = Repository.logicalDayKey(Date())
                    result = isToday
                        ? evidence.evaluate(now: Int(Date().timeIntervalSince1970),
                                            zone: .current, day: day)
                        : nil
                }
                let nowMs = Int(Date().timeIntervalSince1970 * 1000)
                let delayMs = 60_000 - (nowMs % 60_000)
                try? await Task.sleep(nanoseconds: UInt64(delayMs) * 1_000_000)
            }
        }
    }
}
