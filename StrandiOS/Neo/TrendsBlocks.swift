import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - MOVA Trends: days, bars and the coloured metric block
//
// `TrendsView` resolves every point and average. This file only lays those points out as bars.

/// Bank days are "yyyy-MM-dd" read as UTC, so everything here counts and prints in UTC too.
enum TrendsDays {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .gmt
        return c
    }()

    static func date(_ day: String) -> Date? {
        guard let (y, m, d) = WeeklyDigestEngine.parseYMD(day) else { return nil }
        return calendar.date(from: DateComponents(year: y, month: m, day: d))
    }

    static func key(daysAgo n: Int) -> String {
        Repository.localDayKey(Calendar.current.date(byAdding: .day, value: -n, to: Date()) ?? Date())
    }

    static var style: Date.FormatStyle {
        Date.FormatStyle(locale: AppLanguage.activeLocale, calendar: calendar, timeZone: .gmt)
    }

    /// "16 – 22 December", for the page's own heading.
    static func span(from start: Date, to end: Date) -> String {
        let base = Date.IntervalFormatStyle(locale: AppLanguage.activeLocale, calendar: calendar, timeZone: .gmt)
            .day().month(.wide)
        let sameYear = calendar.component(.year, from: start) == calendar.component(.year, from: end)
        return (min(start, end)..<end).formatted(sameYear ? base : base.year())
    }

    /// The first day of a trailing window, or `first` for all history.
    static func start(of window: TrendsView.Range, first: Date?, today: Date) -> Date {
        guard let n = window.days else { return min(first ?? today, today) }
        return calendar.date(byAdding: .day, value: -(n - 1), to: today) ?? today
    }
}

/// A metric's window as bars: a day each when they fit, otherwise the average of a run of days.
struct TrendsBars: Equatable {
    var bars: [NeoBar] = []
    var daysPerBar = 1

    init(_ points: [TrendPoint], window: TrendsView.Range) {
        guard let first = points.first?.date, let last = points.last?.date else { return }
        let today = TrendsDays.date(TrendsDays.key(daysAgo: 0)) ?? last
        let start = min(first, TrendsDays.start(of: window, first: first, today: today)), end = max(today, last)
        func slot(_ d: Date) -> Int { Int((d.timeIntervalSince(start) / 86_400).rounded()) }

        var values = [Double?](repeating: nil, count: slot(end) + 1)
        for p in points where values.indices.contains(slot(p.date)) { values[slot(p.date)] = p.value }
        let n = values.count
        let limit = n <= 31 ? n : n <= 200 ? (n + 6) / 7 : min(24, max(12, (n + 15) / 30))
        let shown = NeoGraph.thin(values, to: limit)
        daysPerBar = max(1, Int((Double(n) / Double(shown.count)).rounded()))

        let style = TrendsDays.style, long = n > 366
        let axis = long ? style.month(.abbreviated).year() : style.day().month(.abbreviated)
        let full = long ? style.day().month(.abbreviated).year() : style.weekday(.abbreviated).day().month(.abbreviated)
        let ticks = Set((0...3).map { $0 * (shown.count - 1) / 3 })
        func day(_ i: Int) -> Date { start.addingTimeInterval(Double(i) * 86_400) }

        bars = shown.enumerated().map { i, value in
            // The same split `NeoGraph.thin` averages over, so a bar's dates are the days inside it.
            let from = i * n / shown.count, to = (i + 1) * n / shown.count - 1
            let label = shown.count <= 8 ? day(from).formatted(style.weekday(.narrow))
                : ticks.contains(i) ? day(i == shown.count - 1 ? to : from).formatted(axis) : ""
            let detail = from == to ? day(from).formatted(full)
                : "\(day(from).formatted(style.day().month(.abbreviated))) – \(day(to).formatted(axisDay(long, style)))"
            return NeoBar(label, value, detail: detail)
        }
    }

    private func axisDay(_ long: Bool, _ style: Date.FormatStyle) -> Date.FormatStyle {
        long ? style.day().month(.abbreviated).year() : style.day().month(.abbreviated)
    }
}

enum TrendsText {
    /// "Up 5", "Down 5" or "Steady" when the move rounds away. nil when there is nothing to compare.
    static func change(_ delta: Double?, _ format: (Double) -> String) -> String? {
        guard let delta else { return nil }
        let size = format(abs(delta))
        if size == format(0) { return String(localized: "Steady") }
        return delta > 0 ? String(localized: "Up \(size)") : String(localized: "Down \(size)")
    }
}

/// The range choices, spread across one white capsule; they scroll sideways when the text is too large to fit.
struct TrendsPills<T: Hashable>: View {
    let items: [T]
    @Binding var selection: T
    let label: (T) -> String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) { row }
                    .onAppear { proxy.scrollTo(selection, anchor: .center) }
            }
        }
        .padding(4)
        .background(StrandPalette.surfaceRaised, in: Capsule())
        .clipShape(Capsule())
    }

    private var row: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.self) { item in
                let on = item == selection
                Button {
                    guard !on else { return }
                    StrandHaptic.selection.play()
                    withAnimation(StrandMotion.interactive) { selection = item }
                } label: {
                    Text(label(item)).font(NeoStyle.unit)
                        .foregroundStyle(on ? StrandPalette.surfaceRaised : StrandPalette.textSecondary)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .frame(minWidth: NeoStyle.minHitTarget, minHeight: NeoStyle.minHitTarget)
                        .background(on ? StrandPalette.textPrimary : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .id(item)
                if item != items.last { Spacer(minLength: 0) }
            }
        }
    }
}

/// Small name-and-value pairs under a graph, on one line when they fit.
struct TrendsStats: View {
    let items: [(name: String, value: String)]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: MovaMetrics.space4) { pairs }
            VStack(alignment: .leading, spacing: 4) { pairs }
        }
    }

    private var pairs: some View {
        ForEach(items, id: \.name) { item in
            HStack(spacing: 4) {
                Text(item.name).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                Text(item.value).font(NeoStyle.unit).monospacedDigit().foregroundStyle(StrandPalette.textPrimary)
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
        }
    }
}

/// One metric: its average for the range, how it moved inside the range, and thick bars.
/// The heading opens the metric's page; the bars are left free to be read by touch.
struct TrendsMetricBlock: View {
    let title: LocalizedStringKey
    /// The title again, for the spoken hint.
    let name: String
    let hue: NeoHue
    let points: [TrendPoint]
    let average: Double?
    var unit: String?
    let bars: [NeoBar]
    var change: Double?
    /// Said only when the chosen range held nothing and a longer one is shown instead.
    var widened: String?
    var scale: ClosedRange<Double>?
    /// nil on Today, where the whole block is already a link.
    var route: TabRoute?
    let format: (Double) -> String
    /// Shorter wording for inside a bar, where a full duration does not fit.
    var barFormat: ((Double) -> String)?

    @Environment(\.dynamicTypeSize) private var typeSize
    /// Settings' "Trend charts". Unset means bars on iPhone.
    @AppStorage(UnitPrefs.trendChartStyleKey) private var chartStyleRaw = TrendChartStyle.bar.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            if let route {
                NavigationLink(value: route) { heading }
                    .buttonStyle(LiquidPressStyle())
                    .accessibilityHint(Text(String(localized: "Opens the full \(name) metric.")))
            } else {
                heading
            }
            if let widened {
                Text(widened).font(NeoStyle.label).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if points.isEmpty {
                Text("Not enough data for this window.").font(NeoStyle.body)
                    .foregroundStyle(StrandPalette.textSecondary)
            } else {
                if TrendChartStyle(rawValue: chartStyleRaw) == .line {
                    TrendChart(points: points, gradient: Gradient(colors: [hue.solid, hue.solid]),
                               valueRange: scale ?? NeoGraph.scale(points.map(\.value)),
                               showsBars: false, height: 124, valueFormat: format,
                               accessibilityLabel: name)
                        .allowsHitTesting(route != nil)
                } else {
                    NeoPillars(bars, hue: hue, height: 124, range: scale, format: barFormat ?? format)
                        .allowsHitTesting(route != nil)
                }
                TrendsStats(items: [
                    (String(localized: "Lowest"), points.map(\.value).min().map(format) ?? "–"),
                    (String(localized: "Highest"), points.map(\.value).max().map(format) ?? "–"),
                    (String(localized: "Days"), "\(points.count)"),
                ])
            }
        }
        .neoBlock(hue)
    }

    private var heading: some View {
        let big = typeSize.isAccessibilitySize
        let layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: MovaMetrics.space2))
            : AnyLayout(HStackLayout(alignment: .top, spacing: MovaMetrics.space2))
        return layout {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    Text(title).font(NeoStyle.name)
                    if route != nil {
                        Image(systemName: "chevron.right").font(NeoStyle.noteStrong)
                            .foregroundStyle(StrandPalette.textSecondary).accessibilityHidden(true)
                    }
                }
                .foregroundStyle(StrandPalette.textPrimary)
                NeoNumber(average.map(format), unit: unit)
            }
            if !big { Spacer(minLength: 0) }
            if let words = TrendsText.change(change, format) {
                VStack(alignment: big ? .leading : .trailing, spacing: 4) {
                    Text(words).font(NeoStyle.unit).foregroundStyle(StrandPalette.textPrimary)
                        .padding(.horizontal, MovaMetrics.space3)
                        .frame(minHeight: 28)
                        .background(NeoStyle.trackOnHue, in: Capsule())
                    Text("Second half vs first").font(NeoStyle.note).foregroundStyle(StrandPalette.textSecondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
