import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - MOVA Trends: week in review

/// One Monday-to-Sunday week: arrows to step through past weeks, the three scores, the engine's own
/// sentences, and the buttons to share it or make the PDF report.
struct TrendsWeekSection: View {
    let digest: WeeklyDigest
    let name: String
    let atOldest: Bool
    let atNewest: Bool
    let effortScale: EffortScale
    let shareName: String
    let step: (Int) -> Void
    let openReport: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.gap) {
            NeoSectionTitle("Week in review")
            HStack(spacing: MovaMetrics.space2) {
                NeoIconButton(symbol: "chevron.left", label: "Previous week") { step(-1) }
                    .disabled(atOldest).opacity(atOldest ? 0.4 : 1)
                TrendsWeekTitle(name: name, digest: digest).frame(maxWidth: .infinity)
                NeoIconButton(symbol: "chevron.right", label: "Next week") { step(1) }
                    .disabled(atNewest).opacity(atNewest ? 0.4 : 1)
            }
            if digest.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("No readings this week").font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                    Text("Step to another week with the arrows above to see its review.")
                        .font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .neoBlock()
            } else {
                TrendsWeekCard(digest: digest, effortScale: effortScale, explains: true)
            }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                if !digest.isEmpty {
                    Button(action: share) {
                        Text("Share the week").frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(NeoButtonStyle())
                }
                Button(action: openReport) {
                    Text("PDF report").frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(NeoButtonStyle(filled: false))
            }
        }
    }

    private func share() {
        let page = VStack(spacing: MovaMetrics.gap) {
            Text("Week in review").font(NeoStyle.headline).foregroundStyle(StrandPalette.textPrimary)
            TrendsWeekTitle(name: nil, digest: digest)
            TrendsWeekCard(digest: digest, effortScale: effortScale, explains: false)
        }
        .frame(width: 380)
        .padding(MovaMetrics.space6)
        .background(StrandPalette.surfaceBase)
        .environment(\.colorScheme, colorScheme)
        TrendsReportRenderer.exportPNG(page: page, suggestedName: shareName)
    }
}

private struct TrendsWeekTitle: View {
    let name: String?
    let digest: WeeklyDigest

    var body: some View {
        VStack(spacing: 2) {
            if let name { Text(name).font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary) }
            Text("\(weeklyDigestRangeLabel(digest)) · \(String(localized: "\(digest.daysWithData)/7 days"))")
                .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.8)
                .accessibilityLabel(Text(verbatim: "\(weeklyDigestRangeLabel(digest)), \(String(localized: "\(digest.daysWithData) of 7 days had data"))"))
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }
}

/// The part of the week that is both on the page and in the shared picture.
private struct TrendsWeekCard: View {
    let digest: WeeklyDigest
    let effortScale: EffortScale
    /// Tapping a score says what it is out of. Off in the shared picture.
    let explains: Bool

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let scores: [(metric: WeeklyMetric, title: LocalizedStringKey, hue: NeoHue)] = [
            (.charge, "Charge", .charge), (.effort, "Effort", .effort), (.rest, "Rest", .rest),
        ]
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        VStack(alignment: .leading, spacing: MovaMetrics.gap) {
            layout {
                ForEach(scores, id: \.metric) { score in
                    TrendsScore(title: score.title, hue: score.hue, summary: digest.summary(score.metric),
                                spoken: digest.summary(score.metric).map {
                                    WeeklyDigestContent(digest: digest).rowAccessibility($0, effortScale: effortScale)
                                }, effortScale: effortScale, explains: explains)
                }
            }
            Text(rough ? String(localized: "Changes are against the week before. One of the two weeks has only a few days, so treat them as rough.")
                 : String(localized: "Changes are against the week before."))
                .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, MovaMetrics.space1)
            if !digest.focalPoints.isEmpty {
                VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                    ForEach(Array(digest.focalPoints.enumerated()), id: \.offset) { _, line in
                        HStack(spacing: MovaMetrics.space3) {
                            NeoSpot("sparkles", hue: .warm, size: 34)
                            Text(line).font(NeoStyle.body).foregroundStyle(StrandPalette.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .neoBlock()
            }
        }
    }

    private var rough: Bool {
        [WeeklyMetric.charge, .effort, .rest].contains { digest.summary($0).map(WeeklyDigestChipStyle.neutralizesTone) ?? false }
    }
}

private struct TrendsScore: View {
    let title: LocalizedStringKey
    let hue: NeoHue
    let summary: WeeklyMetricSummary?
    let spoken: String?
    let effortScale: EffortScale
    let explains: Bool
    @State private var showing = false

    var body: some View {
        if explains {
            Button { showing = true } label: { tile }
                .buttonStyle(LiquidPressStyle())
                .popover(isPresented: $showing, arrowEdge: .bottom) {
                    VStack(spacing: MovaMetrics.space1) {
                        Text(title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                        Text(outOf).font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                    }
                    .padding(MovaMetrics.space4)
                    .accessibilityElement(children: .combine)
                    .presentationCompactAdaptation(.popover)
                }
                .accessibilityLabel(spoken.map { Text(verbatim: $0) } ?? Text(title))
        } else {
            tile
        }
    }

    private var tile: some View { NeoScoreTile(title, value: value, note: note, hue: hue) }

    private var isEffort: Bool { summary?.metric == .effort }
    private var outOf: String {
        String(localized: "of \(isEffort ? UnitFormatter.effortScaleMax(effortScale) : "100")")
    }

    private var value: String? {
        guard let summary, summary.thisWeek.n > 0 else { return nil }
        return isEffort ? UnitFormatter.effortDisplay(summary.thisWeek.mean, scale: effortScale)
            : "\(Int(summary.thisWeek.mean.rounded()))"
    }

    private var note: String {
        guard let summary, summary.weekOverWeek.current.n > 0, summary.weekOverWeek.previous.n > 0 else {
            return String(localized: "No comparison")
        }
        let size = WeeklyDigestContent.deltaText(summary)
        return summary.wowDelta > 0 ? String(localized: "Up \(size)")
            : summary.wowDelta < 0 ? String(localized: "Down \(size)") : String(localized: "Steady")
    }
}
