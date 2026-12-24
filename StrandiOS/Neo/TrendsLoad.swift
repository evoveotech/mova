import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

// MARK: - MOVA Trends: training load and the year

/// Training load as a three-part bar with a marker, then the longer fitness and fatigue figures.
struct TrendsLoadSection: View {
    let load: TrainingLoadEngine.Result
    /// Last 7 days of Effort over the last 28: the same ratio Today's readiness shows.
    let ratio: Double?
    let minimumDays: Int
    let establishedDays: Int

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.gap) {
            NeoSectionTitle("Training load")
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                balance
                Divider().overlay(NeoStyle.track)
                if load.isAvailable { history } else {
                    Text("Needs \(minimumDays)+ consecutive days of Effort to begin. \(load.contiguousDays) so far.")
                        .font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .neoBlock()
        }
    }

    private var balance: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            HStack(alignment: .firstTextBaseline) {
                Text(ratio.map(Self.word) ?? String(localized: "No balance yet"))
                    .font(NeoStyle.tileNumber).lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: MovaMetrics.space2)
                if let ratio {
                    Text(String(format: "%.2f", locale: AppLanguage.activeLocale, ratio))
                        .font(NeoStyle.unit).monospacedDigit()
                }
            }
            .foregroundStyle(StrandPalette.textPrimary)
            TrendsLoadBar(ratio: ratio)
            HStack {
                Text("Too little")
                Spacer(minLength: 4)
                Text("Just right")
                Spacer(minLength: 4)
                Text("Too much")
            }
            .font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
            .lineLimit(1).minimumScaleFactor(0.6)
            .accessibilityHidden(true)
            Text(ratio == nil
                 ? String(localized: "Shows once today has a reading and there are 14 days of Effort.")
                 : String(localized: "Your last 7 days of Effort against your last 28."))
                .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var history: some View {
        let last = load.points.last
        return VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            Text(load.state == .building
                 ? String(localized: "Building, \(load.contiguousDays) of \(establishedDays) days")
                 : String(localized: "42-day fitness vs 7-day fatigue"))
                .font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            TrendsLoadLines(points: load.points)
            NeoKey([.init(String(localized: "CTL · Fitness"), NeoHue.charge.strong),
                      .init(String(localized: "ATL · Fatigue"), NeoHue.effort.strong)])
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: MovaMetrics.space2, alignment: .leading)],
                      alignment: .leading, spacing: MovaMetrics.space2) {
                figure("Fitness", last.map { String(format: "%.1f", $0.chronicLoad) })
                figure("Fatigue", last.map { String(format: "%.1f", $0.acuteLoad) })
                figure("Form", last.map { String(format: "%+.1f", $0.balance) })
                figure("Days", "\(load.contiguousDays)")
            }
        }
    }

    private func figure(_ name: LocalizedStringKey, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
            NeoNumber(value, font: NeoStyle.rowNumber)
        }
        .accessibilityElement(children: .combine)
    }

    /// The readiness engine's own cut-offs: 0.8, 1.3 and 1.5.
    static func word(_ ratio: Double) -> String {
        switch ratio {
        case ..<0.8: return String(localized: "Easing off")
        case ..<1.3: return String(localized: "Balanced")
        case ..<1.5: return String(localized: "Building fast")
        default:     return String(localized: "Spiking")
        }
    }
}

private struct TrendsLoadBar: View {
    let ratio: Double?

    var body: some View {
        Canvas { ctx, size in
            let gap: CGFloat = 6, room = size.width - gap * 2, tall: CGFloat = 20, y = (size.height - tall) / 2
            // Each part's share of the bar, the ratios it covers, and its colour.
            let parts: [(share: CGFloat, range: ClosedRange<Double>, color: Color)] = [
                (0.30, 0...0.8, NeoHue.plain.mid), (0.41, 0.8...1.3, NeoHue.charge.mid),
                (0.29, 1.3...2, NeoHue.effort.mid),
            ]
            var x: CGFloat = 0, marker: CGFloat?
            for (i, part) in parts.enumerated() {
                let w = room * part.share
                ctx.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: tall), cornerRadius: tall / 2),
                         with: .color(part.color))
                if let ratio, marker == nil, ratio < part.range.upperBound || i == parts.count - 1 {
                    marker = x + w * NeoGraph.fraction(ratio, in: part.range)
                }
                x += w + gap
            }
            if let marker, let ratio {
                let at = CGPoint(x: min(size.width - 16, max(16, marker)), y: size.height / 2)
                func dot(_ r: CGFloat) -> Path {
                    Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2))
                }
                ctx.fill(dot(16), with: .color(StrandPalette.surfaceRaised))
                ctx.fill(dot(12), with: .color(ratio < 0.8 ? NeoHue.plain.strong
                                               : ratio < 1.3 ? NeoHue.charge.strong : NeoHue.effort.strong))
            }
        }
        .frame(height: 34)
        .accessibilityHidden(true)
    }
}

/// Fitness as a filled hill with fatigue as a thick line over it.
private struct TrendsLoadLines: View {
    let points: [TrainingLoadEngine.Point]

    var body: some View {
        let first = points.first.flatMap { TrendsDays.date($0.day) }, last = points.last.flatMap { TrendsDays.date($0.day) }
        let style = points.count > 366 ? TrendsDays.style.month(.abbreviated).year()
            : TrendsDays.style.day().month(.abbreviated)
        VStack(spacing: 4) {
            Canvas { ctx, size in
                let fitness = NeoGraph.thin(points.map(\.chronicLoad), to: 60).compactMap { $0 }
                let fatigue = NeoGraph.thin(points.map(\.acuteLoad), to: 60).compactMap { $0 }
                let top = max(1, (fitness + fatigue).max() ?? 1) * 1.08
                let hill = curve(fitness, top, size)
                var fill = hill
                fill.addLine(to: CGPoint(x: size.width, y: size.height))
                fill.addLine(to: CGPoint(x: 0, y: size.height))
                fill.closeSubpath()
                ctx.fill(fill, with: .color(NeoHue.charge.pale))
                let pen = StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)
                ctx.stroke(hill, with: .color(NeoHue.charge.strong), style: pen)
                ctx.stroke(curve(fatigue, top, size), with: .color(NeoHue.effort.strong), style: pen)
            }
            .frame(height: 110)
            .clipShape(RoundedRectangle(cornerRadius: MovaMetrics.space3, style: .continuous))
            HStack {
                if let first { Text(first.formatted(style)) }
                Spacer()
                if let last { Text(last.formatted(style)) }
            }
            .font(NeoStyle.note).foregroundStyle(StrandPalette.textSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Training load: chronic vs acute"))
    }

    private func curve(_ values: [Double], _ top: Double, _ size: CGSize) -> Path {
        let at = values.enumerated().map { i, v in
            CGPoint(x: size.width * CGFloat(i) / CGFloat(max(1, values.count - 1)),
                    y: 3 + (size.height - 6) * (1 - v / top))
        }
        var path = Path()
        guard let first = at.first, let last = at.last else { return path }
        path.move(to: first)
        for (a, b) in zip(at, at.dropFirst()) {
            path.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
        }
        path.addLine(to: last)
        return path
    }
}

/// A dot per day of Charge: the last twelve months, or every year on record when all history is chosen.
struct TrendsYear {
    struct Group: Identifiable {
        /// 0 when the months run across a new year and need no heading.
        let id: Int
        var months: [(name: String, days: [Color?])]
    }

    private(set) var groups: [Group] = []
    private(set) var high = 0, medium = 0, low = 0
    let everything: Bool
    var scored: Int { high + medium + low }

    init(_ days: [DailyMetric], everything: Bool) {
        self.everything = everything
        var scores: [String: Double] = [:]
        for d in days { if let r = d.recovery { scores[d.day] = r } }
        guard let (y, m, d) = WeeklyDigestEngine.parseYMD(TrendsDays.key(daysAgo: 0)) else { return }
        let now = y * 12 + m - 1
        var from = now - 11
        if everything, let first = days.first?.day, let (fy, fm, _) = WeeklyDigestEngine.parseYMD(first) {
            from = min(from, fy * 12 + fm - 1)
        }
        var names = TrendsDays.calendar
        names.locale = AppLanguage.activeLocale
        for month in from...now {
            let year = month / 12, number = month % 12 + 1
            let start = TrendsDays.calendar.date(from: DateComponents(year: year, month: number, day: 1))
            let length = month == now ? d : start.flatMap { TrendsDays.calendar.range(of: .day, in: .month, for: $0)?.count } ?? 30
            let dots: [Color?] = (1...length).map { day in
                guard let v = scores[String(format: "%04d-%02d-%02d", year, number, day)] else { return nil }
                if v < 34 { low += 1; return Self.lowColor }
                if v < 67 { medium += 1; return NeoHue.charge.mid }
                high += 1
                return NeoHue.charge.strong
            }
            let row = (name: names.veryShortStandaloneMonthSymbols[number - 1], days: dots)
            let group = everything ? year : 0
            if groups.last?.id == group { groups[groups.count - 1].months.append(row) }
            else { groups.append(Group(id: group, months: [row])) }
        }
    }

    static let lowColor = NeoStyle.stageAwake
}

struct TrendsYearSection: View {
    let year: TrendsYear

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.gap) {
            NeoSectionTitle(year.everything ? "All your days" : "Your year",
                              note: String(localized: "Charge, \(year.scored) days"))
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                ForEach(year.groups) { group in
                    if group.id > 0 {
                        Text(verbatim: "\(group.id)").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    }
                    NeoYearDots(months: group.months, accessibilityLabel: spoken)
                        .accessibilityHidden(group.id != year.groups.first?.id)
                }
                NeoKey([.init(String(localized: "High"), NeoHue.charge.strong),
                          .init(String(localized: "Medium"), NeoHue.charge.mid),
                          .init(String(localized: "Low"), TrendsYear.lowColor),
                          .init(String(localized: "No data"), NeoStyle.track)])
            }
            .neoBlock()
        }
    }

    private var spoken: String {
        String(localized: "Charge by day: \(year.high) high, \(year.medium) medium, \(year.low) low.")
    }
}
