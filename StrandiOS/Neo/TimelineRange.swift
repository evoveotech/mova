import SwiftUI
import StrandDesign
import WhoopStore

// MARK: - Deep timeline over longer ranges

/// How much time the Deep timeline shows. A day is drawn from seconds; anything longer from the daily
/// values the rest of the app already uses, so the numbers agree with Trends.
enum TimelineSpan: CaseIterable, Identifiable {
    case day, week, month, year, all
    var id: Self { self }

    var title: String {
        switch self {
        case .day:   return String(localized: "Day")
        case .week:  return String(localized: "Week")
        case .month: return String(localized: "Month")
        case .year:  return String(localized: "Year")
        case .all:   return String(localized: "All")
        }
    }

    /// Days in one screenful; nil for everything.
    var length: Int? {
        switch self {
        case .day:   return 1
        case .week:  return 7
        case .month: return 30
        case .year:  return 365
        case .all:   return nil
        }
    }
}

struct TimelineSpanPicker: View {
    @Binding var span: TimelineSpan

    var body: some View {
        HStack(spacing: 0) {
            ForEach(TimelineSpan.allCases) { item in
                let on = item == span
                Button {
                    guard !on else { return }
                    StrandHaptic.selection.play()
                    span = item
                } label: {
                    Text(item.title).font(NeoStyle.unit).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(on ? StrandPalette.surfaceRaised : StrandPalette.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: NeoStyle.minHitTarget)
                        .background(on ? StrandPalette.textPrimary : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(StrandPalette.surfaceRaised, in: Capsule())
    }
}

/// One track as bars over a week, month, year or all the history there is.
struct TimelineLong: View {
    let metric: Repository.TimelineMetric
    let span: TimelineSpan
    let days: [DailyMetric]
    let fahrenheit: Bool
    @State private var back = 0

    private struct Point { let date: Date; let value: Double }

    var body: some View {
        let all = points
        let end = Calendar.current.date(byAdding: .day, value: -back * (span.length ?? 0),
                                        to: Calendar.current.startOfDay(for: Date())) ?? Date()
        let start = span.length.flatMap { Calendar.current.date(byAdding: .day, value: 1 - $0, to: end) }
            ?? all.first?.date ?? end
        let shown = all.filter { $0.date >= start && $0.date <= end }
        let values = shown.map(\.value)
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            if span != .all {
                TimelineDays(title: "\(Self.full.string(from: start)) – \(Self.full.string(from: end))",
                             atLatest: back == 0, previous: "Earlier", next: "Later") { delta in
                    back = max(0, back - delta)
                }
            }
            if let name {
                VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                    Text(name).font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                    NeoNumber(average(values).map(format), unit: unit, font: NeoStyle.heroNumber)
                    if values.isEmpty {
                        Text("Not enough data for this window.").font(NeoStyle.body)
                            .foregroundStyle(StrandPalette.textSecondary)
                    } else {
                        NeoPillars(bars(shown, from: start, to: end), hue: metric.hue, height: 180, format: format)
                    }
                    InsightsRow {
                        NeoFact("Lowest", value: values.min().map(format))
                        NeoFact("Highest", value: values.max().map(format))
                        NeoFact("Days", value: "\(values.count)")
                    }
                }
                .neoBlock(metric.hue, radius: NeoStyle.heroRadius)
                InsightsNote(caption)
            } else {
                InsightsNote(String(localized: "\(metric.title) is only recorded moment by moment. Choose Day to see it."))
            }
        }
        .onChange(of: span) { _, _ in back = 0 }
    }

    // MARK: Values

    /// The daily value behind each track, or nil where the app keeps none.
    private var name: String? {
        switch metric {
        case .hr:          return String(localized: "Resting heart rate")
        case .hrv:         return String(localized: "Nightly HRV")
        case .spo2:        return String(localized: "Sleeping SpO₂")
        case .skinTemp:    return String(localized: "Skin temperature, difference from usual")
        case .respiration: return String(localized: "Sleeping respiration")
        case .motion, .bandSleepState, .ouraMovement: return nil
        }
    }

    private var points: [Point] {
        days.compactMap { day -> Point? in
            let value: Double?
            switch metric {
            case .hr:          value = day.restingHr.map(Double.init)
            case .hrv:         value = day.avgHrv
            case .spo2:        value = day.spo2Pct
            case .skinTemp:    value = day.skinTempDevC.map { fahrenheit ? $0 * 1.8 : $0 }
            case .respiration: value = day.respRateBpm
            case .motion, .bandSleepState, .ouraMovement: value = nil
            }
            guard let value, value.isFinite, let date = Self.key.date(from: day.day) else { return nil }
            return Point(date: date, value: value)
        }
        .sorted { $0.date < $1.date }
    }

    private var unit: String {
        switch metric {
        case .hr:       return "bpm"
        case .hrv:      return "ms"
        case .spo2:     return "%"
        case .skinTemp: return fahrenheit ? "°F" : "°C"
        default:        return ""
        }
    }

    private func format(_ value: Double) -> String {
        switch metric {
        case .skinTemp:    return String(format: "%+.1f", value)
        case .respiration: return String(format: "%.1f", value)
        default:           return String(Int(value.rounded()))
        }
    }

    private func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    // MARK: Bars

    /// A bar a day up to a month; an average a month beyond that; a year each past two years.
    private func bars(_ shown: [Point], from start: Date, to end: Date) -> [NeoBar] {
        let calendar = Calendar.current
        if let length = span.length, length <= 30 {
            let byDay = Dictionary(shown.map { ($0.date, $0.value) }, uniquingKeysWith: { _, new in new })
            return (0..<length).compactMap { offset in
                guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
                let label = length <= 7 ? Self.letter.string(from: date)
                    : (length - 1 - offset) % 7 == 0 ? Self.number.string(from: date) : ""
                return NeoBar(label, byDay[date], detail: Self.full.string(from: date))
            }
        }
        let months = (calendar.dateComponents([.month], from: start, to: end).month ?? 0) + 1
        let yearly = months > 24
        let part: Calendar.Component = yearly ? .year : .month
        let grouped = Dictionary(grouping: shown) { calendar.dateInterval(of: part, for: $0.date)?.start ?? $0.date }
        var out: [NeoBar] = []
        var date = calendar.dateInterval(of: part, for: start)?.start ?? start
        while date <= end {
            let label = yearly ? Self.year.string(from: date)
                : months <= 13 ? Self.monthLetter.string(from: date)
                : calendar.component(.month, from: date) % 6 == 1 ? Self.month.string(from: date) : ""
            out.append(NeoBar(label, average(grouped[date]?.map(\.value) ?? []),
                                detail: (yearly ? Self.year : Self.monthYear).string(from: date)))
            guard let next = calendar.date(byAdding: part, value: 1, to: date) else { break }
            date = next
        }
        return out
    }

    private var caption: String {
        switch span {
        case .day, .week, .month: return String(localized: "One bar a day. Tap or slide to read one.")
        case .year, .all:         return String(localized: "Each bar is an average. Tap or slide to read one.")
        }
    }

    // MARK: Dates

    private static let key: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static let full = template("dMMMyyyy")
    private static let number = template("d")
    private static let month = template("MMM")
    private static let monthYear = template("MMMMyyyy")
    private static let year = template("yyyy")
    private static let letter = pattern("EEEEE")
    private static let monthLetter = pattern("MMMMM")

    private static func template(_ t: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = AppLanguage.activeLocale
        f.setLocalizedDateFormatFromTemplate(t)
        return f
    }

    private static func pattern(_ p: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = AppLanguage.activeLocale
        f.dateFormat = p
        return f
    }
}
