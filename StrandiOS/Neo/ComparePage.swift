import SwiftUI
import StrandDesign

// MARK: - MOVA Compare: picked readings, bars side by side, and how each pair moves

enum CompareLook {
    /// By place in the selection, so two readings never share a colour.
    static func hue(_ slot: Int) -> NeoHue { [.charge, .heart, .rest, .warm][slot % 4] }

    static func date(_ day: Int, year: Bool = false) -> String {
        let f = year ? long : short
        f.locale = AppLanguage.activeLocale
        f.setLocalizedDateFormatFromTemplate(year ? "EEEdMMMyyyy" : "dMMM")
        return f.string(from: Date(timeIntervalSince1970: Double(day) * 86_400))
    }

    static func letter(_ day: Int) -> String {
        utc.veryShortStandaloneWeekdaySymbols[((day + 4) % 7 + 7) % 7]
    }

    /// Days since 1970 from "yyyy-MM-dd", without a formatter: a long range has thousands of them.
    static func dayNumber(_ key: String) -> Int? {
        let part = key.split(separator: "-").compactMap { Int($0) }
        guard part.count == 3, (1...12).contains(part[1]), (1...31).contains(part[2]) else { return nil }
        let y = part[1] <= 2 ? part[0] - 1 : part[0], era = (y >= 0 ? y : y - 399) / 400, yoe = y - era * 400
        let doy = (153 * (part[1] + (part[1] > 2 ? -3 : 9)) + 2) / 5 + part[2] - 1
        return era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
    }

    private static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.locale = AppLanguage.activeLocale
        return c
    }()
    private static let short = formatter()
    private static let long = formatter()
    private static func formatter() -> DateFormatter {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }
}

/// The picked readings, with the last tile adding another.
struct ComparePicks<Add: View>: View {
    let series: [CompareSeries]
    let effortScale: EffortScale
    let places: Int
    let remove: (MetricDescriptor) -> Void
    @ViewBuilder let menu: (AnyView) -> Add
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let column = GridItem(.flexible(), spacing: 10)
        VStack(alignment: .leading, spacing: 10) {
            if series.isEmpty { InsightsNote(String(localized: "Nothing selected yet.")) }
            LazyVGrid(columns: textSize.isAccessibilitySize ? [column] : [column, column], spacing: 10) {
                ForEach(series) { tile($0) }
                if places > 0 { menu(AnyView(addTile)) }
            }
            if places == 0 {
                InsightsNote(String(localized: "Four is the most you can compare. Remove one to add another."))
            }
        }
    }

    private func tile(_ s: CompareSeries) -> some View {
        let hue = CompareLook.hue(s.slot)
        return VStack(alignment: .leading, spacing: 1) {
            HStack {
                Circle().fill(hue.strong).frame(width: 18, height: 18).accessibilityHidden(true)
                Spacer()
                Button { remove(s.metric) } label: {
                    Image(systemName: "xmark").font(.system(.subheadline, weight: .bold))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(s.metric.title)")
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(s.metric.title).font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(2).minimumScaleFactor(0.8)
                InsightsText(s.rows.isEmpty ? String(localized: "No data")
                             : String(localized: "\(s.metric.format(s.realMin, effortScale: effortScale)) to \(s.metric.format(s.realMax, effortScale: effortScale))"))
            }
            .padding(.trailing, MovaMetrics.space2)
            .accessibilityElement(children: .combine)
        }
        .padding(EdgeInsets(top: 6, leading: 14, bottom: 12, trailing: 6))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(hue.pale, in: RoundedRectangle(cornerRadius: NeoStyle.cardRadius, style: .continuous))
    }

    private var addTile: some View {
        VStack(spacing: 4) {
            Image(systemName: "plus").font(.system(.title2, weight: .semibold))
            Text("Add metric").font(NeoStyle.button)
            Text(places == 1 ? String(localized: "1 place left") : String(localized: "\(places) places left"))
                .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
        }
        .foregroundStyle(StrandPalette.textPrimary)
        .frame(maxWidth: .infinity, minHeight: 97, maxHeight: .infinity)
        .background(NeoStyle.track, in: RoundedRectangle(cornerRadius: NeoStyle.cardRadius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: NeoStyle.cardRadius, style: .continuous))
    }
}

/// Bars side by side, each reading on its own low-to-high scale. A long range is averaged down so the bars
/// stay thick, while the figures above always name one real day.
struct CompareBars: View {
    let series: [CompareSeries]
    let effortScale: EffortScale
    @State private var picked: Int?
    private let model: Model

    private struct Model {
        /// Averaged and scaled to 0...1: one list per series, one value per group.
        var bars: [[Double?]] = []
        var first = 0
        var count = 0
        var groups = 0
        /// Every day that holds at least one reading, ascending.
        var known: [Int] = []
        var values: [Int: [Int: Double]] = [:]
        var daysPerBar: Int { groups == 0 ? 1 : Int((Double(count) / Double(groups)).rounded(.up)) }

        init(_ series: [CompareSeries]) {
            for (i, s) in series.enumerated() {
                for row in s.rows {
                    guard let day = CompareLook.dayNumber(row.day) else { continue }
                    values[day, default: [:]][i] = row.value
                }
            }
            known = values.keys.sorted()
            guard let low = known.first, let high = known.last else { return }
            first = low
            count = high - low + 1
            let limit = max(7, 322 / (series.count * 6 + 4))
            groups = min(count, limit)
            bars = series.indices.map { i in
                NeoGraph.thin((low...high).map { values[$0]?[i] }, to: limit).map { $0.map(series[i].normalized) }
            }
        }

        func group(of day: Int) -> Int {
            guard groups < count else { return day - first }
            // The same split `NeoGraph.thin` makes.
            return (0..<groups).last { $0 * count / groups <= day - first } ?? 0
        }

        func nearest(_ day: Int) -> Int? { known.min { abs($0 - day) < abs($1 - day) } }
    }

    init(series: [CompareSeries], effortScale: EffortScale) {
        self.series = series
        self.effortScale = effortScale
        model = Model(series)
    }

    private var day: Int? { picked.flatMap { model.values[$0] == nil ? nil : $0 } ?? model.known.last }

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            HStack(alignment: .center) {
                Text(day.map { CompareLook.date($0, year: true) } ?? "–").font(NeoStyle.name)
                    .foregroundStyle(StrandPalette.textPrimary)
                Spacer(minLength: MovaMetrics.space2)
                InsightsTag(String(localized: "Tap or drag a day"))
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 98), spacing: MovaMetrics.space2, alignment: .topLeading)],
                      alignment: .leading, spacing: MovaMetrics.space2) {
                ForEach(Array(series.enumerated()), id: \.element.id) { i, s in
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 6) {
                            Circle().fill(CompareLook.hue(s.slot).strong).frame(width: 11, height: 11)
                            Text(s.metric.title).font(NeoStyle.unit).lineLimit(2).minimumScaleFactor(0.7)
                        }
                        Text(day.flatMap { model.values[$0]?[i] }.map { s.metric.format($0, effortScale: effortScale) } ?? "–")
                            .font(NeoStyle.number).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                    }
                    .foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityElement(children: .combine)
                }
            }
            InsightsText(caption, font: NeoStyle.note)
            graph
        }
        .neoBlock()
    }

    private var caption: String {
        let scale = String(localized: "Tall is that reading's high, short is its low.")
        guard model.groups < model.count else { return scale }
        return scale + " " + String(localized: "Each bar averages about \(model.daysPerBar) days.")
    }

    private var graph: some View {
        GeometryReader { geo in
            Canvas { ctx, size in draw(&ctx, size) }
                .contentShape(Rectangle())
                .onTapGesture { pick($0.x, geo.size.width) }
                .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { d in
                    if abs(d.translation.width) > abs(d.translation.height) { pick(d.location.x, geo.size.width) }
                })
        }
        .frame(height: 236)
        .accessibilityElement()
        .accessibilityLabel(Text(spoken))
        .accessibilityAdjustableAction { direction in
            guard let day, let i = model.known.firstIndex(of: day) else { return }
            picked = model.known[min(model.known.count - 1, max(0, i + (direction == .increment ? 1 : -1)))]
        }
    }

    private var spoken: String {
        series.map { s in
            String(localized: "\(s.metric.title), range \(s.metric.format(s.realMin, effortScale: effortScale)) to \(s.metric.format(s.realMax, effortScale: effortScale))")
        }.joined(separator: ". ")
    }

    private func pick(_ x: CGFloat, _ width: CGFloat) {
        guard model.count > 0, width > 0 else { return }
        let at = min(model.count - 1, max(0, Int(x / width * CGFloat(model.count))))
        let next = model.nearest(model.first + at)
        if next != picked { picked = next }
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        guard model.groups > 0 else { return }
        let base = size.height - 30, step = size.width / CGFloat(model.groups)
        let gap: CGFloat = model.groups <= 8 ? 7 : 4
        let wide = min(66, step - gap), bar = (wide - CGFloat(series.count - 1)) / CGFloat(max(1, series.count))
        let on = day.map(model.group)
        for g in 0..<model.groups {
            let x = CGFloat(g) * step + (step - wide) / 2
            if g == on {
                ctx.fill(Path(roundedRect: CGRect(x: x - 3, y: 0, width: wide + 6, height: size.height),
                              cornerRadius: min(16, wide / 2 + 3), style: .continuous), with: .color(NeoStyle.track))
            }
            for (j, s) in series.enumerated() {
                guard let share = model.bars[j][g] else { continue }
                let tall = 22 + share * (base - 46)
                ctx.fill(Path(roundedRect: CGRect(x: x + CGFloat(j) * (bar + 1), y: base - tall, width: bar, height: tall),
                              cornerRadius: bar / 2), with: .color(CompareLook.hue(s.slot).strong))
            }
            let text: String
            if model.groups == model.count, model.groups <= 7 { text = CompareLook.letter(model.first + g) }
            else if g == 0 { text = CompareLook.date(model.first) }
            else if g == model.groups - 1 { text = CompareLook.date(model.first + model.count - 1) }
            else { continue }
            let words = ctx.resolve(Text(text).font(.system(size: 13, weight: g == on ? .heavy : .semibold))
                .foregroundColor(g == on ? StrandPalette.textPrimary : StrandPalette.textSecondary))
            let half = words.measure(in: size).width / 2
            ctx.draw(words, at: CGPoint(x: min(size.width - half - 4, max(half + 4, x + wide / 2)), y: size.height - 14))
        }
    }
}

/// Two circles that overlap more the closer the pair moves, whichever way it moves.
struct ComparePairCard: View {
    let first: CompareSeries
    let second: CompareSeries
    let r: Double
    let signed: String
    let strength: String
    let days: Int

    private var sentence: String {
        guard abs(r) >= 0.3 else { return String(localized: "No clear relationship. They move largely independently.") }
        let a = first.metric.title, b = second.metric.title
        return r < 0 ? String(localized: "When \(a) rises, \(b) tends to fall.")
                     : String(localized: "When \(a) rises, \(b) tends to rise.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            InsightsRow(spacing: 14) {
                circles
                VStack(alignment: .leading, spacing: 0) {
                    InsightsText(String(localized: "\(first.metric.title) and \(second.metric.title)"),
                                 font: NeoStyle.name, color: StrandPalette.textPrimary)
                    Text(signed).font(NeoStyle.blockNumber).monospacedDigit().foregroundStyle(StrandPalette.textPrimary)
                    InsightsText(strength)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            InsightsText(sentence, font: NeoStyle.body, color: StrandPalette.textPrimary)
            InsightsText(String(localized: "\(days) overlapping days"))
        }
        .neoBlock()
        .accessibilityElement(children: .combine)
    }

    private var circles: some View {
        let apart = 62 - min(abs(r), 1) * 56
        return ZStack {
            Circle().fill(CompareLook.hue(first.slot).mid).frame(width: 60, height: 60).offset(x: -apart / 2)
            Circle().fill(CompareLook.hue(second.slot).strong.opacity(0.72)).frame(width: 60, height: 60).offset(x: apart / 2)
        }
        .frame(width: 124, height: 72)
        .accessibilityHidden(true)
    }
}
