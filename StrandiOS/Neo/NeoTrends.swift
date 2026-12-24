import SwiftUI
import StrandDesign
import WhoopStore

/// The page's title, with the dates being shown and the report button.
struct TrendsHeader: View {
    /// nil until there is history to show.
    let dates: String?
    let openReport: () -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: MovaMetrics.space3) {
            VStack(alignment: .leading, spacing: 2) {
                if let dates {
                    Text(dates).font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
                }
                Text("Trends").font(NeoStyle.screenTitle).foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            if dates != nil {
                NeoIconButton(symbol: "square.and.arrow.up", label: "Export trends report", action: openReport)
            }
        }
        .padding(.horizontal, MovaMetrics.space1)
    }
}

/// The verdict on the range chosen in Trends, with Charge as bars and the character on the newest one: a party
/// after three good days in a row, otherwise the mood of the average. `TrendsView` passes the points it resolved.
struct TrendsHero: View {
    let points: [TrendPoint]
    let average: Double?
    let bars: [NeoBar]
    let streak: Int
    /// The average of the equally long stretch just before this one, if there was one.
    let previous: Double?
    /// Days in the window being shown; nil for all history, which has nothing before it to compare with.
    let span: Int?
    let change: Double?
    let widened: String?

    var body: some View {
        if let average {
            let party = streak >= 3
            let mood: CharacterMood = party ? .party : .forCharge(average)
            VStack(alignment: .leading, spacing: MovaMetrics.space2) {
                NavigationLink(value: TabRoute.metric("recovery")) { verdict(average, party: party) }
                    .buttonStyle(LiquidPressStyle())
                    .accessibilityHint(Text(String(localized: "Opens the full Charge metric.")))
                if let widened {
                    Text(widened).font(NeoStyle.label).foregroundStyle(NeoStyle.onScene)
                        .fixedSize(horizontal: false, vertical: true)
                }
                NeoPillars(bars, hue: .charge, height: 270, range: 0...100, topperSize: NeoTopper.size(104)) {
                    NeoTopper(mood: mood)
                }
                TrendsStats(items: [
                    (String(localized: "Peak"), whole(points.map(\.value).max())),
                    (String(localized: "Low"), whole(points.map(\.value).min())),
                    (String(localized: "Days"), "\(points.count)"),
                ])
                if let words = TrendsText.change(change, { "\(Int($0.rounded()))" }) {
                    TrendsStats(items: [(String(localized: "Second half vs first"), words)])
                }
            }
            .padding(NeoStyle.blockPadding)
            .background(NeoStyle.scene(mood).sky,
                        in: RoundedRectangle(cornerRadius: NeoStyle.heroRadius, style: .continuous))
            // The sky is a picture and stays the same in dark mode, so what is drawn on it must too.
            .environment(\.colorScheme, .light)
        } else {
            VStack(alignment: .leading, spacing: MovaMetrics.space2) {
                Text("Charge").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                Text("Not enough data for this window.").font(NeoStyle.body)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            .neoBlock()
        }
    }

    private func whole(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))" } ?? "–" }

    private func verdict(_ average: Double, party: Bool) -> some View {
        let mean = Int(average.rounded())
        let line = comparison(mean, named: party)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(party ? String(localized: "\(streak) good days in a row")
                        : String(localized: "Charge averaged \(mean)"))
                    .font(NeoStyle.headline)
                Image(systemName: "chevron.right").font(NeoStyle.label).accessibilityHidden(true)
            }
            .foregroundStyle(NeoStyle.onScene)
            if let line { Text(line).font(NeoStyle.body).foregroundStyle(NeoStyle.onSceneSoft) }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: NeoStyle.minHitTarget, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// Names the days it compares with, so it cannot be read as the second-half change below the bars.
    private func comparison(_ mean: Int, named: Bool) -> String? {
        guard let previous, let span else { return named ? String(localized: "Charge averaged \(mean).") : nil }
        let delta = mean - Int(previous.rounded())
        if named {
            return delta == 0 ? String(localized: "Charge averaged \(mean), the same as the \(span) days before.")
                : delta > 0 ? String(localized: "Charge averaged \(mean), up \(delta) on the \(span) days before.")
                : String(localized: "Charge averaged \(mean), down \(-delta) on the \(span) days before.")
        }
        return delta == 0 ? String(localized: "The same as the \(span) days before.")
            : delta > 0 ? String(localized: "Up \(delta) on the \(span) days before.")
            : String(localized: "Down \(-delta) on the \(span) days before.")
    }

    /// The average Charge of the `span` days that end just before the window starts.
    static func previous(_ days: [DailyMetric], span: Int?) -> Double? {
        guard let span else { return nil }
        let start = TrendsDays.key(daysAgo: span - 1), before = TrendsDays.key(daysAgo: span * 2 - 1)
        let earlier = days.filter { $0.day >= before && $0.day < start }.compactMap(\.recovery)
        return earlier.isEmpty ? nil : earlier.reduce(0, +) / Double(earlier.count)
    }

    /// Consecutive days at 67 or above, ending today, or yesterday while today is unscored.
    static func streak(_ days: [DailyMetric]) -> Int {
        var scored: [String: Double] = [:]
        for d in days { if let r = d.recovery { scored[d.day] = r } }
        var ago = scored[TrendsDays.key(daysAgo: 0)] == nil ? 1 : 0, run = 0
        while let v = scored[TrendsDays.key(daysAgo: ago)], v >= 67 { run += 1; ago += 1 }
        return run
    }
}
