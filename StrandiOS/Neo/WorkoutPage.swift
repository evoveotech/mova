import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - Workouts: the parts of the page that only take plain figures

/// The last seven days: total time, and a bar per day with the character on the newest one.
struct WorkoutWeekBlock: View, Equatable {
    let total: String?
    let detail: String
    let bars: [NeoBar]

    static func == (a: Self, b: Self) -> Bool { a.total == b.total && a.detail == b.detail && a.bars == b.bars }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Last 7 days").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            NeoNumber(total, font: NeoStyle.heroNumber)
            Text(detail).font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            NeoPillars(bars, hue: .effort, height: 216, range: 0...max(bars.compactMap(\.value).max() ?? 1, 1),
                         topperSize: NeoTopper.size(92), format: { String(localized: "\(Int($0.rounded()))m") }) {
                NeoTopper(mood: .train)
            }
            .padding(.top, MovaMetrics.space2)
        }
        .neoBlock(.effort, radius: NeoStyle.heroRadius)
    }
}

/// One sport on its own colour: time, how many, and where the heart rate sat.
struct WorkoutSportTile: View {
    let sport: String
    let time: String?
    let lines: [String]
    /// Minutes in zones one to five, when the sessions carry them.
    let zones: [Double]?

    var body: some View {
        let hue = WorkoutLook.hue(sport)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: MovaMetrics.space2) {
                Text(WorkoutSource.displaySport(sport)).font(NeoStyle.name).lineLimit(2).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: sportSymbol(sport)).font(NeoStyle.cardTitle).foregroundStyle(hue.strong)
                    .accessibilityHidden(true)
            }
            NeoNumber(time, font: NeoStyle.factNumber)
            ForEach(lines, id: \.self) { line in
                Text(line).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            }
            Spacer(minLength: 0)
            if let zones, zones.reduce(0, +) > 0 { zoneStrip(zones).padding(.top, 6) }
        }
        .foregroundStyle(StrandPalette.textPrimary)
        .frame(maxHeight: .infinity, alignment: .top)
        .neoBlock(hue, radius: NeoStyle.factRadius, padding: 14)
        .accessibilityElement(children: .combine)
    }

    private func zoneStrip(_ minutes: [Double]) -> some View {
        let total = max(minutes.reduce(0, +), 0.001)
        return GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(Array(minutes.enumerated()), id: \.offset) { i, m in
                    if m > 0 {
                        Capsule().fill(WorkoutZone.color(i + 1)).frame(width: max(4, (geo.size.width - 8) * m / total))
                    }
                }
            }
        }
        .frame(height: 10)
        .clipped()
        .accessibilityElement()
        .accessibilityLabel(Text("Heart-rate zone split: \(minutes.enumerated().map { String(localized: "zone \($0.offset + 1) \(Int(($0.element / total * 100).rounded())) percent") }.joined(separator: ", "))"))
    }
}

/// How far the heart rate fell after hard workouts, one bar per workout.
struct WorkoutRecoveryBlock: View {
    struct Point: Equatable {
        let date: Date
        let one: Int?
        let two: Int?
        let five: Int?
    }

    let points: [Point]
    @State private var minutes = 1

    private func value(_ p: Point) -> Int? { minutes == 1 ? p.one : minutes == 2 ? p.two : p.five }

    var body: some View {
        let known = points.filter { value($0) != nil }
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            SegmentedPillControl([1, 2, 5], selection: $minutes, fillsAvailableWidth: true) {
                String(localized: "\($0) min")
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("Latest workout").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                NeoNumber(known.last.flatMap(value).map(String.init), unit: String(localized: "bpm"))
            }
            .accessibilityElement(children: .combine)
            if known.isEmpty {
                Text("No reading at this time after a workout yet.").font(NeoStyle.body)
                    .foregroundStyle(StrandPalette.textSecondary)
            } else {
                NeoPillars(bars(known), hue: .charge, height: 170,
                             range: NeoGraph.scale(known.compactMap { value($0).map(Double.init) }, fromZero: true),
                             format: { String(localized: "\(Int($0.rounded())) bpm") })
            }
            Text("Each bar shows how many beats per minute your heart rate changed after exercise. Only high-intensity workouts with recorded post-workout heart rate are included.")
                .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .neoBlock(.charge)
    }

    private func bars(_ known: [Point]) -> [NeoBar] {
        known.enumerated().map { i, p in
            let name = p.date.formatted(.dateTime.day().month(.abbreviated))
            let labelled = known.count <= 5 || i == 0 || i == known.count - 1
            return NeoBar(labelled ? name : "", value(p).map(Double.init), detail: name)
        }
    }
}

/// Thirteen weeks of active calories, a dot a day. Darker is more.
struct WorkoutCalorieBlock: View {
    let grid: ActivityHeatmap.Grid
    let total: String
    let today: String

    private static func color(_ level: Int) -> Color {
        switch level {
        case 0:  return NeoStyle.trackOnHue
        case 1:  return NeoHue.warm.mid.opacity(0.6)
        case 2:  return NeoHue.warm.mid
        case 3:  return NeoHue.warm.strong.opacity(0.75)
        default: return NeoHue.warm.strong
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            HStack(alignment: .firstTextBaseline) {
                NeoNumber(total, unit: String(localized: "kcal"))
                Spacer(minLength: MovaMetrics.space2)
                if grid.streak > 0 {
                    Text("\(grid.streak)").font(NeoStyle.rowNumber).foregroundStyle(StrandPalette.textPrimary)
                    Text(grid.streak == 1 ? "day in a row" : "days in a row").font(NeoStyle.caption)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
            }
            Canvas(rendersAsynchronously: false) { ctx, size in draw(ctx, size) }
                .aspectRatio(13.0 / 7.8, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .accessibilityElement()
                .accessibilityLabel(Text("Active calories, last 13 weeks: \(total) kcal"))
            HStack(spacing: 5) {
                Text("Less")
                ForEach(0..<5, id: \.self) { Circle().fill(Self.color($0)).frame(width: 12, height: 12) }
                Text("More")
            }
            .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            .accessibilityHidden(true)
        }
        .neoBlock(.warm)
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let cols = grid.columns.count
        guard cols > 0 else { return }
        let left: CGFloat = 20, top: CGFloat = 18
        let step = min((size.width - left) / CGFloat(cols), (size.height - top) / 7), dot = step * 0.84
        func word(_ s: String) -> Text {
            Text(s).font(StrandFont.style(.caption, weight: .semibold)).foregroundColor(StrandPalette.textSecondary)
        }
        let days = Calendar.current.veryShortWeekdaySymbols, months = Calendar.current.shortMonthSymbols
        for r in stride(from: 0, to: 7, by: 2) where days.count == 7 {
            ctx.draw(word(days[(r + 1) % 7]), at: CGPoint(x: 0, y: top + (CGFloat(r) + 0.5) * step), anchor: .leading)
        }
        var shown = 0
        for (c, column) in grid.columns.enumerated() {
            if let day = column.first(where: { $0.day != nil })?.day, let m = Int(day.dropFirst(5).prefix(2)),
               (1...12).contains(m), m != shown {
                shown = m
                ctx.draw(word(months[m - 1]), at: CGPoint(x: left + CGFloat(c) * step, y: 0), anchor: .topLeading)
            }
            for (r, cell) in column.enumerated() where cell.day != nil {
                let box = CGRect(x: left + CGFloat(c) * step, y: top + CGFloat(r) * step, width: dot, height: dot)
                ctx.fill(Path(ellipseIn: box), with: .color(Self.color(cell.level)))
                if cell.day == today {
                    ctx.stroke(Path(ellipseIn: box), with: .color(StrandPalette.textPrimary), lineWidth: 2)
                }
            }
        }
    }
}

/// One session on its sport's colour.
struct WorkoutSessionRow: View {
    enum Mark { case none, picked, open, locked }

    let sport: String
    let when: String
    let detail: String
    let effort: String
    let mark: Mark

    var body: some View {
        let hue = WorkoutLook.hue(sport)
        HStack(spacing: MovaMetrics.space3) {
            switch mark {
            case .none:   NeoSpot(sportSymbol(sport), hue: hue, size: 48)
            case .picked: NeoSpot("checkmark", hue: .plain, size: 48)
            case .locked: NeoSpot("lock.fill", hue: hue, size: 48).opacity(StrandPalette.disabledOpacity)
            case .open:
                Circle().strokeBorder(hue.strong, lineWidth: 3).frame(width: 48, height: 48).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(WorkoutSource.displaySport(sport)).font(NeoStyle.cardTitle)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(when).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                if !detail.isEmpty {
                    Text(detail).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: MovaMetrics.space2)
            VStack(alignment: .trailing, spacing: 0) {
                Text(effort).font(NeoStyle.factNumber).monospacedDigit().foregroundStyle(StrandPalette.textPrimary)
                Text("Effort").font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            }
            .lineLimit(1)
        }
    }
}

/// A plain search field in a white pill.
struct WorkoutFindField: View {
    @Binding var text: String
    let prompt: LocalizedStringKey
    var fill: Color = NeoHue.plain.pale

    var body: some View {
        HStack(spacing: MovaMetrics.space2) {
            Image(systemName: "magnifyingglass").foregroundStyle(StrandPalette.textSecondary).accessibilityHidden(true)
            TextField(prompt, text: $text).textFieldStyle(.plain).foregroundStyle(StrandPalette.textPrimary)
                .submitLabel(.search).autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(StrandPalette.textSecondary)
                        .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear search"))
            }
        }
        .font(NeoStyle.bodyStrong)
        .padding(.leading, MovaMetrics.space4)
        .padding(.trailing, text.isEmpty ? MovaMetrics.space4 : 0)
        .frame(minHeight: 48)
        .background(fill, in: Capsule())
    }
}
