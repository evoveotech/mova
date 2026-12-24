import SwiftUI
import StrandDesign

// MARK: - One source's reading over a range
//
// Apple Health and Mi Band both show a list of dated values with an average, a lowest and a highest. The page
// that loads them picks the range; these only draw what they are given.

struct DataReading {
    struct Point {
        /// The day as stored, read in UTC.
        let day: Date
        let value: Double
    }

    let name: LocalizedStringKey
    let hue: NeoHue
    let points: [Point]
    /// How many readings and over what range, as the page words it.
    let note: String
    /// Set when the chosen range was empty and a longer one is shown instead.
    var widened = false
    var fromZero = false
    /// The value with its unit.
    let format: (Double) -> String

    var values: [Double] { points.map(\.value) }
    var latest: Double? { points.last?.value }
    var mean: Double? { points.isEmpty ? nil : values.reduce(0, +) / Double(points.count) }
    var lowest: Double? { values.min() }
    var highest: Double? { values.max() }

    func text(_ value: Double?) -> String { value.map(format) ?? "–" }

    /// "Today", or "As of 19 Dec".
    var asOf: String? {
        guard let day = points.last?.day else { return nil }
        if DataDay.key(day) == Repository.localDayKey(Date()) { return settingsText("Today") }
        return settingsText("As of \(DataDay.short(day))")
    }

    /// One bar per reading, or one per run of readings when there are too many to tell apart.
    func bars(limit: Int, labels: Bool) -> [NeoBar] {
        let count = points.count, groups = min(limit, count)
        guard groups > 0, let first = points.first?.day, let last = points.last?.day else { return [] }
        let averages = NeoGraph.thin(values, to: groups)
        let span = last.timeIntervalSince(first) / 86_400
        let marks: Set<Int> = groups <= 8 ? [] : [0, groups / 3, groups * 2 / 3, groups - 1]
        return averages.enumerated().map { i, value in
            let from = points[i * count / groups].day, to = points[(i + 1) * count / groups - 1].day
            let detail = from == to ? DataDay.short(from) : settingsText("\(DataDay.short(from)) to \(DataDay.short(to))")
            let label: String
            if !labels { label = "" }
            else if groups <= 8 {
                label = span < 7 ? DataDay.weekday(from) : groups <= 5 || i % 2 == 0 ? DataDay.short(from) : ""
            } else { label = marks.contains(i) ? (span > 200 ? DataDay.month(from) : DataDay.short(from)) : "" }
            return NeoBar(label, value, detail: detail)
        }
    }

    var barRange: ClosedRange<Double> { NeoGraph.scale(values, fromZero: fromZero) }
}

/// Stored days are plain yyyy-MM-dd words, so they are read and written in one fixed zone.
enum DataDay {
    private static func formatter(_ set: (DateFormatter) -> Void) -> DateFormatter {
        let f = DateFormatter()
        f.locale = AppClock.formattingLocale
        f.timeZone = TimeZone(identifier: "UTC")
        set(f)
        return f
    }

    private static let shortFormatter = formatter { $0.setLocalizedDateFormatFromTemplate("dMMM") }
    private static let monthFormatter = formatter { $0.setLocalizedDateFormatFromTemplate("MMMyy") }
    private static let weekdayFormatter = formatter { $0.dateFormat = "EEEEE" }
    private static let keyFormatter = formatter { f in
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
    }

    static func short(_ day: Date) -> String { shortFormatter.string(from: day) }
    static func month(_ day: Date) -> String { monthFormatter.string(from: day) }
    static func weekday(_ day: Date) -> String { weekdayFormatter.string(from: day) }
    static func key(_ day: Date) -> String { keyFormatter.string(from: day) }
    static func date(_ key: String) -> Date? { keyFormatter.date(from: key) }
}

/// A printed value with its unit set small. Durations and grouped numbers stay whole.
struct DataValue: View {
    let text: String?
    var font: Font = NeoStyle.blockNumber

    init(_ text: String?, font: Font = NeoStyle.blockNumber) {
        self.text = text
        self.font = font
    }

    var body: some View {
        let parts = split
        NeoNumber(parts.0, unit: parts.1, font: font)
    }

    private var split: (String?, String?) {
        guard let text else { return (nil, nil) }
        if text.hasSuffix("%") { return (String(text.dropLast()), "%") }
        guard let gap = text.lastIndex(where: \.isWhitespace) else { return (text, nil) }
        let tail = text[text.index(after: gap)...]
        return tail.contains(where: \.isNumber) ? (text, nil) : (String(text[..<gap]), String(tail))
    }
}

/// Average, lowest, highest and how many, in a row under a graph.
struct DataStats: View {
    let items: [(LocalizedStringKey, String)]
    @Environment(\.dynamicTypeSize) private var textSize

    init(_ items: [(LocalizedStringKey, String)]) { self.items = items }

    init(_ reading: DataReading) {
        self.init([("Average", reading.text(reading.mean)), ("Lowest", reading.text(reading.lowest)),
                   ("Highest", reading.text(reading.highest)), ("Readings", "\(reading.points.count)")])
    }

    var body: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: MovaMetrics.space2))
            : AnyLayout(HStackLayout(alignment: .top, spacing: MovaMetrics.space2))
        layout {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.0).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                    Text(item.1).font(NeoStyle.rowNumber).monospacedDigit().foregroundStyle(StrandPalette.textPrimary)
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// A reading with the width of the page: its newest value, its bars, and its numbers.
struct DataChartBlock: View {
    let reading: DataReading
    /// Leads with the average of the range instead of the newest value.
    var leadsWithMean = false

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(reading.name).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    DataValue((leadsWithMean ? reading.mean : reading.latest).map(reading.format))
                }
                Spacer(minLength: MovaMetrics.space2)
                if let tag = leadsWithMean ? settingsText("Average") : reading.asOf, !reading.points.isEmpty {
                    DataTag(tag)
                }
            }
            .accessibilityElement(children: .combine)
            if reading.points.count > 1 {
                NeoPillars(reading.bars(limit: reading.points.count <= 31 ? 31 : 13, labels: true), hue: reading.hue,
                             height: 146, range: reading.barRange, format: reading.format)
                DataStats(reading)
                if reading.widened { SettingsBody(reading.note) }
            } else {
                SettingsBody(reading.points.isEmpty ? settingsText("No readings recorded.") : reading.note)
            }
        }
        .neoBlock(reading.hue)
    }
}

/// The same reading at half width.
struct DataChartTile: View {
    let reading: DataReading
    var leadsWithMean = false
    /// Off when a table on the page already gives the average, lowest and highest.
    var showsRange = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(reading.name).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(2).minimumScaleFactor(0.8)
            DataValue((leadsWithMean ? reading.mean : reading.latest).map(reading.format), font: NeoStyle.tileNumber)
            Spacer(minLength: MovaMetrics.space2)
            if reading.points.count > 1 {
                NeoPillars(reading.bars(limit: 9, labels: false), hue: reading.hue, height: 78,
                             range: reading.barRange, format: reading.format)
            }
            VStack(alignment: .leading, spacing: 2) {
                if reading.points.isEmpty {
                    Text("No readings recorded.")
                } else {
                    if showsRange, reading.points.count > 1 {
                        Text(leadsWithMean ? settingsText("Now \(reading.text(reading.latest))")
                             : settingsText("Average \(reading.text(reading.mean))"))
                            .foregroundStyle(StrandPalette.textPrimary)
                        Text("\(reading.text(reading.lowest)) to \(reading.text(reading.highest))")
                    } else if let asOf = reading.asOf {
                        Text(asOf)
                    }
                    Text(reading.note)
                }
            }
            .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .neoBlock(reading.hue, radius: NeoStyle.readingRadius, padding: 15)
    }
}

/// A block that says why there is nothing to show.
struct DataEmptyBlock<Action: View>: View {
    let title: String
    let text: String
    @ViewBuilder var action: () -> Action

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            HStack(spacing: MovaMetrics.space3) {
                NeoEmptyMark()
                SettingsWords(title: title, note: text)
            }
            .accessibilityElement(children: .combine)
            action()
        }
        .dataQuiet()
    }
}

/// Shown while a history is being read.
struct DataLoadingBlock: View {
    let text: String
    var body: some View {
        HStack(spacing: MovaMetrics.space3) {
            ProgressView()
            Text(text).font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
        }
        .neoBlock()
        .accessibilityElement(children: .combine)
    }
}
