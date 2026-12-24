import SwiftUI
import StrandDesign
import WhoopStore

// MARK: - MOVA Explore: every metric, by category then by source

struct ExplorePage: View {
    /// metric.id → whether its series is empty. A metric that is absent has not been checked yet.
    let emptyByID: [String: Bool]
    let probing: Bool
    @EnvironmentObject private var repo: Repository
    @State private var refreshing = false

    var body: some View {
        ScrollViewReader { proxy in
            ScreenScaffold(title: "Explore", subtitle: "Every signal, one tap deep.",
                           onRefresh: { await repo.refresh() }, lazy: true,
                           trailing: {
                               NeoIconButton(symbol: "arrow.clockwise", label: "Refresh") { refresh() }
                                   .disabled(refreshing)
                                   .opacity(refreshing ? 0.4 : 1)
                           }) {
                LazyVStack(alignment: .leading, spacing: MovaMetrics.space3) {
                    if probing || refreshing {
                        HStack(spacing: MovaMetrics.space2) {
                            ProgressView().controlSize(.small)
                            InsightsText(String(localized: "Scanning your data…"))
                        }
                        .accessibilityElement(children: .combine)
                    }
                    NavigationLink { FullDayChartView() } label: { ExploreTimelineBanner() }
                        .buttonStyle(.plain)
                        .simultaneousGesture(TapGesture().onEnded { StrandHaptic.selection.play() })
                    ExploreJump { category in
                        withAnimation(StrandMotion.interactive) { proxy.scrollTo(category, anchor: .top) }
                    }
                    ForEach(MetricCatalog.categories, id: \.self) { category in
                        if !MetricCatalog.inCategory(category).isEmpty {
                            ExploreCategory(category: category, emptyByID: emptyByID).id(category)
                        }
                    }
                }
            }
        }
    }

    private func refresh() {
        refreshing = true
        Task {
            await repo.refresh()
            refreshing = false
        }
    }
}

private enum ExploreLook {
    static func hue(_ category: String) -> NeoHue {
        switch category {
        case "Heart":     return .heart
        case "Charge":    return .charge
        case "Rest":      return .rest
        case "Effort":    return .effort
        case "Health":    return .oxygen
        case "Nutrition": return .warm
        case "Mind":      return .breath
        default:          return .plain
        }
    }

    static func symbol(_ category: String) -> String {
        switch category {
        case "Heart":     return "heart"
        case "Charge":    return "bolt"
        case "Rest":      return "moon"
        case "Effort":    return "figure.run"
        case "Health":    return "scalemass"
        case "Nutrition": return "fork.knife"
        case "Mind":      return "face.smiling"
        default:          return "circle"
        }
    }

    static func source(_ metric: MetricDescriptor) -> String {
        switch metric.source {
        case "nutrition-csv": return String(localized: "From your food tracker")
        case "mova-mood":     return String(localized: "From your check-ins")
        default:              return String(localized: "From \(metric.sourceLabel)")
        }
    }
}

/// The way into the Deep timeline, over the newest day's own heart rate. No strip when there is none.
private struct ExploreTimelineBanner: View {
    @EnvironmentObject private var repo: Repository
    @State private var spans: [NeoCapsules.Span?] = []

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Deep Timeline").font(NeoStyle.headline)
                    Text("Every second of your day, zoomable.").font(NeoStyle.body)
                }
                .foregroundStyle(Color.white)
                .multilineTextAlignment(.leading)
                Spacer(minLength: MovaMetrics.space2)
                InsightsDisc(symbol: "chevron.right", fill: .white, color: NeoStyle.onScene)
            }
            if spans.contains(where: { $0 != nil }) { strip }
        }
        .padding(NeoStyle.blockPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NeoHue.heart.solid, in: RoundedRectangle(cornerRadius: NeoStyle.heroRadius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: NeoStyle.heroRadius, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Deep Timeline, every second of your day, zoomable")
        .accessibilityAddTraits(.isButton)
        .task(id: repo.refreshSeq) { await load() }
    }

    private var strip: some View {
        Canvas { ctx, size in
            let known = spans.compactMap { $0 }
            let low = known.map(\.low).min() ?? 0, high = known.map(\.high).max() ?? 1
            let range = low...max(high, low + 1), step = size.width / CGFloat(max(1, spans.count)), bar = step - 4
            let peak = spans.indices.max { (spans[$0]?.high ?? -1) < (spans[$1]?.high ?? -1) }
            for (i, span) in spans.enumerated() {
                guard let span else { continue }
                let top = (size.height - bar) * (1 - NeoGraph.fraction(span.high, in: range))
                let foot = (size.height - bar) * (1 - NeoGraph.fraction(span.low, in: range)) + bar
                ctx.fill(Path(roundedRect: CGRect(x: CGFloat(i) * step + 2, y: top, width: bar, height: foot - top),
                              cornerRadius: bar / 2),
                         with: .color(.white.opacity(i == peak ? 1 : 0.7)))
            }
        }
        .frame(height: 84)
    }

    private func load() async {
        let today = Repository.logicalDayStart(Date())
        let day = min(today, await repo.latestDataDayStart() ?? today)
        let from = Int(day.timeIntervalSince1970), slot = 86_400 / 20
        let buckets = await repo.hrBuckets(from: from, to: from + 86_400)
        guard !Task.isCancelled else { return }
        spans = (0..<20).map { i in
            let part = buckets.filter { $0.ts >= from + i * slot && $0.ts < from + (i + 1) * slot }
            guard let low = part.map(\.bpm).min(), let high = part.map(\.bpm).max() else { return nil }
            return .init(low, high)
        }
    }
}

/// One round icon per category, to jump down the page.
private struct ExploreJump: View {
    let go: (String) -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if textSize > .xLarge {
            ScrollView(.horizontal, showsIndicators: false) { HStack(alignment: .top, spacing: MovaMetrics.space3) { buttons } }
        } else {
            HStack(alignment: .top, spacing: 0) { buttons }
        }
    }

    private var buttons: some View {
        ForEach(MetricCatalog.categories, id: \.self) { category in
            let hue = ExploreLook.hue(category)
            Button {
                StrandHaptic.selection.play()
                go(category)
            } label: {
                VStack(spacing: 5) {
                    InsightsDisc(symbol: ExploreLook.symbol(category), fill: hue.pale, color: hue.strong, size: 46)
                    Text(category == "Nutrition" ? String(localized: "Food") : MetricCatalog.categoryDisplayName(category))
                        .font(NeoStyle.noteStrong).foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Goes to that part of the list")
        }
    }
}

private struct ExploreCategory: View {
    let category: String
    let emptyByID: [String: Bool]

    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    @Environment(\.dynamicTypeSize) private var textSize

    private struct Group: Identifiable {
        let id: String
        var metrics: [MetricDescriptor]
    }

    private var groups: [Group] {
        MetricCatalog.inCategory(category).reduce(into: []) { out, metric in
            let name = ExploreLook.source(metric)
            if let i = out.firstIndex(where: { $0.id == name }) { out[i].metrics.append(metric) }
            else { out.append(Group(id: name, metrics: [metric])) }
        }
    }

    var body: some View {
        let hue = ExploreLook.hue(category), groups = groups
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: ExploreLook.symbol(category)).font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(hue.strong).frame(width: 28).accessibilityHidden(true)
                Text(MetricCatalog.categoryDisplayName(category)).font(NeoStyle.sectionTitle)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Text("\(groups.reduce(0) { $0 + $1.metrics.count })").font(NeoStyle.factNumber).monospacedDigit()
            }
            .foregroundStyle(StrandPalette.textPrimary)
            .padding(.horizontal, 6)
            ForEach(groups) { group in
                Text(group.id).font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
                    .padding(.horizontal, 6).padding(.top, 5)
                    .accessibilityAddTraits(.isHeader)
                tiles(group.metrics)
            }
        }
        .neoBlock(hue, padding: 12)
    }

    @ViewBuilder private func tiles(_ metrics: [MetricDescriptor]) -> some View {
        let across = textSize > .xLarge ? 1 : 2
        ForEach(Array(stride(from: 0, to: metrics.count, by: across)), id: \.self) { i in
            HStack(spacing: 6) {
                ForEach(metrics[i..<min(i + across, metrics.count)]) { tile($0) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tile(_ metric: MetricDescriptor) -> some View {
        let empty = emptyByID[metric.id] ?? false
        let system = UnitSystem(rawValue: unitSystemRaw) ?? .metric
        let unit = metric.displayUnit(system: system,
                                      temperature: UnitPrefs.resolveTemperature(system: system, override: temperatureRaw),
                                      effortScale: UnitPrefs.resolveEffortScale(effortScaleRaw))
        let spoken = unit.isEmpty ? MetricCatalog.categoryDisplayName(metric.category) : unit
        // Pushed directly, like every other row here: a value and destination pair opened it twice (#38).
        return NavigationLink { MetricDetailView(metric: metric) } label: {
            HStack(spacing: 6) {
                Text(metric.title).font(NeoStyle.unit)
                    .foregroundStyle(empty ? StrandPalette.textSecondary : StrandPalette.textPrimary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text(empty ? String(localized: "No data") : unit).font(NeoStyle.note.weight(.semibold))
                    .foregroundStyle(StrandPalette.textSecondary).fixedSize()
            }
            .padding(.horizontal, 13).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 50, maxHeight: .infinity)
            .background(NeoStyle.trackOnHue, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture().onEnded { StrandHaptic.selection.play() })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(empty ? "\(metric.title), \(spoken), no data" : "\(metric.title), \(spoken)")
        .accessibilityAddTraits(.isButton)
    }
}
