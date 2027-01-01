#if !os(watchOS)
// TrendChart is a Swift Charts view with .onContinuousHover (unavailable on watchOS); the watch
// never shows it, so the whole file is excluded there. iOS/macOS unchanged.
import SwiftUI
import Charts

// MARK: - Trend Chart (§9.4 Trends)
//
// A line/area chart whose line is gradient-stroked by value — reusable for
// recovery / HRV / RHR / strain trends. The gradient defaults to the recovery
// scale (so a recovery-over-time line travels deep-gold → pale-gold by daily
// score), but any gradient + value-range can be supplied — pass the blue sleep
// ramp for sleep, the teal HRV scale for HRV, the amber strain ramp for strain.

/// The index runs that `hrGapSegments` implies: one range per unbroken stretch, in order.
///
/// Charts can hand a segment id to the plotting library and let it split the line. A hand-drawn sparkline
/// cannot, so it needs the runs themselves to know where to lift the pen. Same rule, same source of truth,
/// rather than a second walk that could disagree with the first (#2082).
///
/// An empty input yields no runs. A run of one is still a run: a lone bucket between two gaps is real data
/// and a caller that drops it would be hiding a reading rather than a gap.
public func hrGapRuns(segments: [String]) -> [ClosedRange<Int>] {
    guard !segments.isEmpty else { return [] }
    var runs: [ClosedRange<Int>] = []
    var start = 0
    for i in 1..<segments.count where segments[i] != segments[i - 1] {
        runs.append(start...(i - 1))
        start = i
    }
    runs.append(start...(segments.count - 1))
    return runs
}

/// Segment ids for a bucketed time series, changing wherever the series SKIPS a bucket.
///
/// A bucket aggregate only emits rows for buckets that had samples, so an hour the strap was off simply
/// is not in the list. Without this the line joins the two neighbours across that hour and draws a
/// steady climb the wearer never had, which is a reading invented out of an absence. Handing these to
/// `TrendPoint.segment` renders the two sides as separate lines, so a gap looks like a gap.
///
/// A step of exactly one bucket is contiguous. Anything longer means at least one bucket held nothing,
/// and that is the break. No tolerance for "just one missing": a five-minute hole is still five minutes
/// of invention, and the stress trace made the same call when it stopped drawing through unscored hours.
///
/// Byte-identical twin of the Kotlin `hrGapSegmentIds`.
public func hrGapSegments(bucketTs: [Int], bucketSeconds: Int) -> [String] {
    var segment = 0
    return bucketTs.enumerated().map { i, ts in
        if i > 0, ts - bucketTs[i - 1] > bucketSeconds { segment += 1 }
        return String(segment)
    }
}

/// One point on a trend line.
public struct TrendPoint: Identifiable, Sendable, Equatable {
    public var date: Date
    public var value: Double
    /// Sequential line-segment identity. Points with different ids are rendered as separate lines, so a
    /// metric can retain history without drawing a false transition across incompatible methods.
    public var segment: String

    /// Stable, content-derived identity (one point per date in a series). A random
    /// `UUID()` defeats Swift Charts' diffing — every render re-identifies all marks
    /// and replays the draw animation; keying on the date lets Charts diff by data.
    public var id: Date { date }

    public init(date: Date, value: Double, segment: String = "default") {
        self.date = date
        self.value = value
        self.segment = segment
    }
}

private struct WorkoutTimeAxisModifier: ViewModifier {
    let range: ClosedRange<Date>?

    init(_ range: ClosedRange<Date>?) { self.range = range }

    func body(content: Content) -> some View {
        if let range {
            content
                .chartXScale(domain: range)
                .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { value in
                    AxisGridLine().foregroundStyle(StrandPalette.hairline.opacity(0.4))
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            Text(Self.elapsedLabel(date, start: range.lowerBound))
                        }
                    }
                    .foregroundStyle(StrandPalette.textTertiary)
                    .font(StrandFont.footnote)
                }
            }
        } else {
            content
        }
    }

    static func elapsedLabel(_ date: Date, start: Date) -> String {
        let elapsed = max(0, Int(date.timeIntervalSince(start)))
        let minutes = elapsed / 60
        if minutes >= 60 { return String(format: "%d:%02d", minutes / 60, minutes % 60) }
        return String(format: String(localized: "%lld minutes"), Int64(minutes))
    }
}

/// Find a reading in the date-sorted, full-resolution series retained by both chart initializers.
/// Binary search avoids scanning every reading on each drag or hover event. Drawing may omit points,
/// but selection must still return the original reading; an equal-distance tie chooses the earlier one.
func nearestTrendPoint(to date: Date, in points: [TrendPoint]) -> TrendPoint? {
    guard !points.isEmpty else { return nil }
    var lower = 0, upper = points.count
    while lower < upper {
        let middle = (lower + upper) / 2
        if points[middle].date < date { lower = middle + 1 } else { upper = middle }
    }
    if lower == 0 { return points[0] }
    if lower == points.count { return points[lower - 1] }
    let before = points[lower - 1], after = points[lower]
    return date.timeIntervalSince(before.date) <= after.date.timeIntervalSince(date) ? before : after
}

public struct TrendChart: View {

    public var points: [TrendPoint]
    /// The gradient the line/area is stroked with (defaults to the recovery scale).
    public var gradient: Gradient
    /// The value range mapped onto the gradient (0 → bottom color, max → top color).
    public var valueRange: ClosedRange<Double>
    /// Whether to draw the soft area fill below the line.
    public var showsArea: Bool
    /// Draw vertical bars from the axis baseline instead of the line + area + points. One value-ramp-
    /// filled `BarMark` per (down-sampled) sample. Display-only — the plotted series is identical; only
    /// the mark geometry changes. Default false (the classic line). `showsArea` is ignored in bar mode.
    public var showsBars: Bool
    public var yAxisStep: Double?
    public var showsBarValues: Bool
    public var largeSelection: Bool
    @State private var selectedPoint: TrendPoint?
    @State private var holdingBar = false

    /// Optional personal-baseline reference, drawn as a dashed rule UNDER the series.
    ///
    /// A reference the readings are judged against, not a second series, so it is dashed and faint. Nil
    /// (the default) draws nothing, and the rule rides the chart's own y domain, so a value outside the
    /// plotted range simply falls off it rather than being clamped to an edge it does not sit on.
    public var baselineValue: Double?
    public var height: CGFloat
    /// Whether hovering reveals a crosshair + tooltip for the nearest point.
    public var showsHover: Bool
    /// Formats a point's value for the tooltip's bold line (default: rounded int).
    public var valueFormat: (Double) -> String
    /// Formats a point's date for the tooltip's secondary line.
    public var dateFormat: (Date) -> String
    /// Optional human-readable series name for VoiceOver (e.g. "HRV trend"). When nil the
    /// element falls back to a generic "Trend" label so it's never unlabeled.
    public var accessibilityLabel: String?
    /// When set, draws a glowing "now" end-cap on the most-recent point — IN the chart's own
    /// coordinate space (via the overlay proxy), so it sits exactly on the line. nil = no cap.
    /// (#458: an earlier sibling-overlay cap guessed the plot insets and floated off the line.)
    public var nowCapColor: Color?
    /// Y-axis domain when it should differ from `valueRange` — e.g. an axis fitted to the data
    /// window (with a little headroom) while the gradient stays anchored to the metric's full
    /// scale. nil = `valueRange`. Widening the TOP of this domain is how a caller keeps a peak
    /// curve and the top axis label clear of the plot clip (see #974); done purely in data space
    /// so it needs no macOS14/iOS17 plot-dimension padding API — works on our macOS13/iOS16 floor.
    public var yDomain: ClosedRange<Double>?
    /// Optional elapsed time window for a workout trace, with workout-relative tick labels.
    public var workoutTimeAxis: ClosedRange<Date>?

    /// spec 036 FR-15: the heavy per-series transforms below used to run in `init` — which runs on
    /// EVERY parent body eval (the chart is a value type rebuilt wherever it's used), so a parent
    /// redrawing at pointer/zoom cadence re-sorted, re-bucketed and re-averaged the whole series each
    /// frame. They're now memoized in `@State`, keyed on the exact inputs, following the
    /// `resultCache`/`modelKey` idiom the app targets use: a body accessor that returns the cache on
    /// hit (computing just for this render on a miss), plus `.onAppear`/`.onChangeCompat` refresh.
    private struct Prepared: Equatable {
        var displayPoints: [TrendPoint]
        var slots: TrendSlots
        var average: Double
        var lowest: Double
        var highest: Double
    }

    private struct PrepareKey: Equatable {
        var points: [TrendPoint]
        var window: ClosedRange<Date>?
        var neo: Bool
        var emptyAverage: Double
    }

    @State private var preparedKey: PrepareKey?
    @State private var preparedCache: Prepared?

    private var prepareKey: PrepareKey {
        PrepareKey(points: points, window: workoutTimeAxis, neo: NeoDesign.enabled,
                   emptyAverage: valueRange.lowerBound)
    }

    /// Returns the memoized transforms when the inputs match, else computes for THIS render only
    /// (never mutating `@State` mid-body — the refresh below persists it for the next render).
    private var prepared: Prepared {
        if preparedKey == prepareKey, let preparedCache { return preparedCache }
        return Self.prepare(sorted: points, key: prepareKey)
    }

    private func refreshPrepared() {
        let key = prepareKey
        guard key != preparedKey else { return }
        preparedKey = key
        preparedCache = Self.prepare(sorted: points, key: key)
    }

    private static func prepare(sorted: [TrendPoint], key: PrepareKey) -> Prepared {
        let vals = sorted.map(\.value)
        return Prepared(
            displayPoints: key.neo ? []
                : ChartDownsample.minMaxBucketed(sorted, threshold: ChartDownsample.markThreshold,
                                                 targetCount: ChartDownsample.targetVertices),
            slots: key.neo ? TrendSlots(sorted, window: key.window) : TrendSlots([], window: key.window),
            average: sorted.isEmpty ? key.emptyAverage : vals.reduce(0, +) / Double(sorted.count),
            lowest: vals.min() ?? 0,
            highest: vals.max() ?? 0
        )
    }

    /// Mean of all point values — from `prepared`, so the area fill's gradient
    /// stop doesn't run an O(n) reduce for every mark on every render.
    private var averageValue: Double { prepared.average }

    /// One-line VoiceOver summary (count + mean + range). Re-formatted per render from the memoized
    /// stats — cheap, and stays honest if the caller's `valueFormat` changes over the same points.
    private var a11ySummary: String {
        if points.isEmpty { return String(localized: "No data", bundle: .module) }
        return String(localized: "\(points.count) points, mean \(valueFormat(prepared.average)), range \(valueFormat(prepared.lowest)) to \(valueFormat(prepared.highest))", bundle: .module)
    }

    public init(
        points: [TrendPoint],
        gradient: Gradient = StrandPalette.recoveryGradient,
        valueRange: ClosedRange<Double> = 0...100,
        showsArea: Bool = true,
        showsBars: Bool = false,
        baselineValue: Double? = nil,
        height: CGFloat = 220,
        showsHover: Bool = true,
        valueFormat: @escaping (Double) -> String = { String(Int($0.rounded())) },
        dateFormat: @escaping (Date) -> String = { TrendChart.defaultDateString($0) },
        accessibilityLabel: String? = nil,
        nowCapColor: Color? = nil,
        yDomain: ClosedRange<Double>? = nil,
        workoutTimeAxis: ClosedRange<Date>? = nil,
        yAxisStep: Double? = nil,
        showsBarValues: Bool = false,
        largeSelection: Bool = false
    ) {
        // Fast-path the sort: callers almost always hand over an already-ordered series, so a linear
        // monotonicity check reuses the array instead of paying O(n log n) + a copy on every init
        // (this init runs on every parent body eval — spec 036 FR-15).
        var isSorted = true
        for (prev, next) in zip(points, points.dropFirst()) where next.date < prev.date {
            isSorted = false; break
        }
        self.points = isSorted ? points : points.sorted { $0.date < $1.date }
        self.gradient = gradient
        self.valueRange = valueRange
        self.showsArea = showsArea
        self.showsBars = showsBars
        self.baselineValue = baselineValue
        self.height = height
        self.showsHover = showsHover
        self.valueFormat = valueFormat
        self.dateFormat = dateFormat
        self.accessibilityLabel = accessibilityLabel
        self.nowCapColor = nowCapColor
        self.yDomain = yDomain
        self.workoutTimeAxis = workoutTimeAxis
        self.yAxisStep = yAxisStep
        self.showsBarValues = showsBarValues
        self.largeSelection = largeSelection
    }

    /// `prepared.slots` — see the `Prepared` memo note above.
    private var slots: TrendSlots { prepared.slots }
    private var ownHue: NeoHue?
    private var topper: AnyView?
    private var topperSize = CGSize.zero

    /// Draws the whole chart in one hue, with `topper` standing on the newest bar.
    public func standing<Topper: View>(hue: NeoHue, topperSize: CGSize, @ViewBuilder topper: () -> Topper) -> TrendChart {
        var copy = self
        copy.ownHue = hue
        copy.topperSize = topperSize
        copy.topper = AnyView(topper())
        return copy
    }

    /// The wearer's own choice of line or bars. Bars until they choose, which is why this has no default.
    @AppStorage("trend.chart.style") private var chosenStyle: String?
    @ScaledMetric(relativeTo: .caption) private var axisText: CGFloat = 12

    /// The x-position the cursor is hovering, in chart-local coordinates.
    @State private var hoverX: CGFloat? = nil

    /// PERF: a 365-day (or longer) series feeds Swift Charts hundreds of LineMark/AreaMark vertices, each
    /// catmullRom-interpolated — far more than the ~360pt plot has pixels, so most are sub-pixel and pure
    /// draw cost. `displayPoints` is the point set actually handed to the marks: full resolution up to a
    /// threshold, else min/max-per-bucket down to roughly the plot pixel width. Min/max bucketing keeps
    /// every visible peak and trough, so the rendered line is pixel-identical on a normal-width chart.
    /// From the `Prepared` memo (not per body/hover eval); hover / now-cap /
    /// accessibility stay on the full-resolution `points` so those readouts are unchanged.
    private var displayPoints: [TrendPoint] { prepared.displayPoints }

    private static let sharedDateFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEE d MMM"; return f
    }()

    /// Default tooltip date format ("EEE d MMM"), exposed so it can seed the
    /// `dateFormat` default argument.
    public static func defaultDateString(_ date: Date) -> String {
        sharedDateFormatter.string(from: date)
    }

    private static func axisNumberLabel(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)))
    }

    /// The point nearest a given chart-local x, using the proxy to map back.
    private func nearestPoint(toX x: CGFloat, proxy: ChartProxy, plot: CGRect) -> TrendPoint? {
        guard !points.isEmpty else { return nil }
        // Map the cursor x (relative to the plot area) back to a Date.
        let relX = x - plot.minX
        guard let date: Date = proxy.value(atX: relX) else { return nil }
        return nearestTrendPoint(to: date, in: points)
    }

    /// The days the x-axis marks, so the marks and their label format agree about which days are shown.
    ///
    /// Spans `displayPoints`, the set the marks are actually built from, rather than `points`. Bucketing
    /// keeps the extremes, so the two agree today; deriving the axis from a collection the chart is not
    /// drawing is the kind of thing that stops being true quietly.
    private var axisDays: [Date] { ChartAxisDays.spanning(displayPoints.map(\.date)) }

    // Map data values onto the unit interval for gradient stops.
    private func unit(_ value: Double) -> Double {
        let lo = valueRange.lowerBound, hi = valueRange.upperBound
        guard hi > lo else { return 0 }
        return min(max((value - lo) / (hi - lo), 0), 1)
    }

    // A vertical gradient keyed to the value axis so the stroke color tracks value.
    private var valueGradient: LinearGradient {
        LinearGradient(gradient: gradient, startPoint: .bottom, endPoint: .top)
    }

    /// The Y domain actually applied to the axis + plot clip: the explicit `yDomain` when a caller
    /// supplied one (e.g. a data-fitted axis with top headroom), else the gradient's `valueRange`.
    /// Exposed internally so a unit test can pin the resolution without rendering the chart.
    var resolvedYDomain: ClosedRange<Double> { yDomain ?? valueRange }

    /// `resolvedYDomain`, floored at (or below) 0 in bar mode so a `BarMark`'s length stays
    /// proportional to its value — see the `.chartYScale` comment in `body` for why. Line mode is
    /// unaffected. Exposed internally alongside `resolvedYDomain` for the same test-without-rendering
    /// reason.
    var plotYDomain: ClosedRange<Double> {
        if let step = yAxisStep, step > 0 {
            return 0...max(step, ceil((points.isEmpty ? 0 : prepared.highest) / step) * step)
        }
        return showsBars ? min(0, resolvedYDomain.lowerBound)...resolvedYDomain.upperBound : resolvedYDomain
    }

    public var body: some View {
        Group {
            if NeoDesign.enabled { neoBody } else { classicBody }
        }
        // Persist the memoized transforms so the next render's `prepared` hits the cache.
        .onAppear { refreshPrepared() }
        .onChangeCompat(of: points) { _ in refreshPrepared() }
        .onChangeCompat(of: workoutTimeAxis) { _ in refreshPrepared() }
    }
    @ViewBuilder private var neoBody: some View {
        let selection = selectedPoint.flatMap { picked in nearestTrendPoint(to: picked.date, in: points) }
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            if largeSelection {
                let point = selection ?? points.last
                let parts = point.map { NeoReadout.split(valueFormat($0.value)) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(point.map { dateFormat($0.date) } ?? "–").font(NeoStyle.name)
                    NeoNumber(parts?.number, unit: parts?.unit)
                }
                .foregroundStyle(StrandPalette.textPrimary)
            }
            GeometryReader { geo in
                Canvas { ctx, size in draw(&ctx, size, selection) }
                    .overlay(alignment: .topLeading) {
                        if selection == nil, let spot = topperSpot(geo.size) {
                            topper.frame(width: topperSize.width, height: topperSize.height)
                                .offset(x: spot.x, y: spot.y)
                                .allowsHitTesting(false)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { at in
                        let next = point(at: at.x, width: geo.size.width)
                        selectedPoint = next?.date == selection?.date ? nil : next
                    }
                    .simultaneousGesture(DragGesture(minimumDistance: 14).onChanged { drag in
                        guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                        selectedPoint = point(at: drag.location.x, width: geo.size.width)
                    }.onEnded { _ in if !largeSelection { selectedPoint = nil } })
            }
            .frame(height: height)
            // A chart inside a link leaves every touch to the link.
            .allowsHitTesting(showsHover)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel.map(Text.init) ?? Text("Trend", bundle: .module))
            .accessibilityValue(Text(a11ySummary))
            .accessibilityHidden(!showsHover && accessibilityLabel == nil)
        }
        .onChange(of: slots.ends) { _ in selectedPoint = nil }
    }
    private func point(at x: CGFloat, width: CGFloat) -> TrendPoint? {
        let bar = slots.barWidth(in: width)
        let share = min(1, max(0, (x - bar / 2) / max(1, width - bar)))
        return nearestTrendPoint(to: slots.start.addingTimeInterval(slots.span * share), in: points)
    }

    /// The bars' scale. A score or a count starts at zero; a narrow band of readings starts just under itself,
    /// so its bars differ enough to see.
    private var barScale: ClosedRange<Double> {
        let known = slots.values.compactMap { $0 }
        if yAxisStep != nil || resolvedYDomain.lowerBound <= 0 {
            return min(0, plotYDomain.lowerBound)...max(plotYDomain.upperBound, 0.0001)
        }
        var scale = NeoGraph.scale(known)
        if let baselineValue { scale = min(scale.lowerBound, baselineValue)...max(scale.upperBound, baselineValue) }
        return scale
    }

    /// One hue for a gradient that only gets lighter or darker, nil for one whose colours mean different values.
    private var hue: NeoHue? {
        if let ownHue { return ownHue }
        if gradient == StrandPalette.strainGradient { return .effort }
        let hues = Set(gradient.stops.map { NeoHue.closest(to: $0.color) }).subtracting([.plain])
        return hues.count > 1 ? nil : hues.first ?? .plain
    }

    private func ground(_ size: CGSize) -> CGFloat { size.height - axisText - 12 }

    /// Where a value's bar ends, leaving room above the tallest for its number or for the topper.
    private func level(_ value: Double, _ scale: ClosedRange<Double>, _ size: CGSize) -> CGFloat {
        let base = ground(size), room = max(26, axisText + 14, topperSize.height)
        return base - max(min(slots.barWidth(in: size.width), 26), NeoGraph.fraction(value, in: scale) * max(10, base - room))
    }

    private func topperSpot(_ size: CGSize) -> CGPoint? {
        guard topper != nil, let i = slots.values.lastIndex(where: { $0 != nil }), let value = slots.values[i] else { return nil }
        let bar = slots.barWidth(in: size.width), count = slots.values.count
        let middle = count > 1 ? CGFloat(i) * (size.width - bar) / CGFloat(count - 1) + bar / 2 : bar / 2
        return CGPoint(x: min(size.width - topperSize.width + 12, max(-12, middle - topperSize.width / 2)),
                       y: level(value, barScale, size) - topperSize.height + 3)
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ selection: TrendPoint?) {
        guard !points.isEmpty else { return }
        let lines = !showsBars && chosenStyle == "line"
        let bar = slots.barWidth(in: size.width), count = slots.values.count
        let base = ground(size)
        let scale = barScale, known = slots.values.compactMap { $0 }
        let step = count > 1 ? (size.width - bar) / CGFloat(count - 1) : 0
        func middle(_ i: Int) -> CGFloat { CGFloat(i) * step + bar / 2 }
        func y(_ value: Double) -> CGFloat { level(value, scale, size) }
        let own = hue, stops = gradient.stops
        let newest = slots.values.lastIndex { $0 != nil }
        let picked = selection.map { slots.index(of: $0.date) }
        // A workout has no "latest day" to single out, so all of it is drawn at full strength.
        let solid = workoutTimeAxis == nil || picked != nil ? picked ?? newest : nil
        func color(_ i: Int, _ value: Double) -> Color {
            let strong = solid == nil || solid == i || lines
            if let own { return strong ? own.strong : own.mid }
            let sampled = StrandPalette.sample(stops: stops, at: unit(value))
            return strong ? sampled : sampled.opacity(0.55)
        }
        func text(_ words: String, _ weight: Font.Weight, _ ink: Color, at spot: CGPoint, leading: Bool = false) {
            let shown = ctx.resolve(Text(words).font(.system(size: axisText, weight: weight)).monospacedDigit().foregroundColor(ink))
            let half = shown.measure(in: size).width / 2
            ctx.draw(shown, at: CGPoint(x: leading ? half : min(size.width - half, max(half, spot.x)), y: spot.y))
        }
        func rule(_ value: Double, _ ink: Color) {
            var path = Path()
            path.move(to: CGPoint(x: 0, y: y(value)))
            path.addLine(to: CGPoint(x: size.width, y: y(value)))
            ctx.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 7]))
        }

        if let gap = yAxisStep, gap > 0 {
            for value in stride(from: gap, through: scale.upperBound, by: gap) {
                rule(value, StrandPalette.textTertiary.opacity(0.6))
                text(Self.axisNumberLabel(value), .semibold, StrandPalette.textSecondary,
                     at: CGPoint(x: 0, y: y(value) - axisText * 0.75), leading: true)
            }
        }

        if lines {
            drawLine(&ctx, middle: middle, y: y, bar: bar, color: color)
        } else {
            for (i, value) in slots.values.enumerated() {
                guard let value else { continue }
                let rect = CGRect(x: middle(i) - bar / 2, y: y(value), width: bar, height: base - y(value))
                ctx.fill(Path(roundedRect: rect, cornerRadius: min(bar / 2, 16), style: .continuous),
                         with: .color(color(i, value)))
            }
        }
        if let baselineValue, scale.contains(baselineValue) { rule(baselineValue, StrandPalette.textSecondary) }

        if picked == nil {
            // Few bars carry their own number. Many name only the highest, which nothing can overlap.
            let every = showsBarValues || count <= 8, high = known.max()
            var named = false
            for (i, value) in slots.values.enumerated() {
                guard let value, every || (value == high && !named) else { continue }
                named = true
                let words = showsBarValues ? Self.axisNumberLabel(value) : NeoReadout.split(valueFormat(value)).number
                let wide = ctx.resolve(Text(words).font(.system(size: axisText, weight: .semibold))).measure(in: size).width
                // A number that fits goes inside its bar, clear of whatever stands on top.
                if own != nil, !lines, wide <= bar - 6, base - y(value) >= axisText * 1.7 {
                    text(words, .semibold, solid == nil || solid == i ? StrandPalette.surfaceRaised : StrandPalette.textPrimary,
                         at: CGPoint(x: middle(i), y: y(value) + axisText * 1.05))
                    continue
                }
                if every, count > 1, wide > step { continue }
                if topper != nil, let newest, abs(middle(i) - middle(newest)) < (topperSize.width + wide) / 2 { continue }
                text(words, .semibold, StrandPalette.textPrimary,
                     at: CGPoint(x: middle(i), y: y(value) - axisText * 0.8 - (lines ? 5 : 0)))
            }
        }

        for (date, words) in axisMarks(size.width) {
            text(words, .semibold, StrandPalette.textSecondary,
                 at: CGPoint(x: bar / 2 + (size.width - bar) * slots.share(of: date), y: size.height - axisText * 0.6))
        }

        if let selection, !largeSelection {
            let words = ctx.resolve(Text("\(dateFormat(selection.date))  \(valueFormat(selection.value))")
                .font(.system(size: axisText + 1, weight: .bold)).foregroundColor(StrandPalette.surfaceRaised))
            let box = words.measure(in: size), wide = box.width + 20, tall = box.height + 8
            let at = bar / 2 + (size.width - bar) * slots.share(of: selection.date)
            let left = min(size.width - wide, max(0, at - wide / 2))
            ctx.fill(Path(roundedRect: CGRect(x: left, y: 0, width: wide, height: tall), cornerRadius: tall / 2),
                     with: .color(StrandPalette.textPrimary))
            ctx.draw(words, at: CGPoint(x: left + wide / 2, y: tall / 2))
        }
    }

    /// The line choice: a fat rounded line with a dot on each reading. It still breaks where the data does.
    private func drawLine(_ ctx: inout GraphicsContext, middle: (Int) -> CGFloat, y: (Double) -> CGFloat,
                          bar: CGFloat, color: (Int, Double) -> Color) {
        let thick = min(8, max(4, bar * 0.4))
        var last: Int?
        for (i, value) in slots.values.enumerated() {
            guard let value else { continue }
            let here = CGPoint(x: middle(i), y: y(value))
            if let last, let before = slots.values[last], slots.segments[last] == slots.segments[i] {
                var path = Path()
                path.move(to: CGPoint(x: middle(last), y: y(before)))
                path.addLine(to: here)
                ctx.stroke(path, with: .color(color(i, value).opacity(0.55)), style: StrokeStyle(lineWidth: thick, lineCap: .round))
            }
            last = i
        }
        for (i, value) in slots.values.enumerated() {
            guard let value else { continue }
            let r = i == slots.values.lastIndex(where: { $0 != nil }) ? thick * 1.3 : thick * 0.85
            ctx.fill(Path(ellipseIn: CGRect(x: middle(i) - r, y: y(value) - r, width: r * 2, height: r * 2)),
                     with: .color(color(i, value)))
        }
    }

    private func axisMarks(_ width: CGFloat) -> [(Date, String)] {
        if let window = workoutTimeAxis {
            return stride(from: 0.0, through: 1.0, by: 0.25).map { share in
                let date = window.lowerBound.addingTimeInterval(slots.span * share)
                return (date, WorkoutTimeAxisModifier.elapsedLabel(date, start: window.lowerBound))
            }
        }
        if slots.span < 86_400, slots.span > 0 {
            return [0, 0.5, 1].map { share in
                let date = slots.start.addingTimeInterval(slots.span * share)
                return (date, date.formatted(date: .omitted, time: .shortened))
            }
        }
        let count = slots.values.count
        if (2...8).contains(count), abs(slots.span / Double(count - 1) - 86_400) < 7_200 {
            return (0..<count).map { i in
                let date = slots.start.addingTimeInterval(slots.span * Double(i) / Double(count - 1))
                return (date, date.formatted(.dateTime.weekday(.narrow)))
            }
        }
        let ends = [slots.start, slots.start.addingTimeInterval(slots.span)]
        var days = ChartAxisDays.spanning(ends, targetLabels: width < 260 || axisText > 15 ? 3 : 5)
        if ChartAxisDays.needsYear(days) { days = ChartAxisDays.spanning(ends, targetLabels: 3) }
        let format = ChartAxisDays.labelFormat(for: days)
        return days.map { ($0, $0.formatted(format)) }
    }
    @ViewBuilder private var classicBody: some View {
        // Resolve against current data so the marker and readout never refer to a removed date.
        let currentSelection = selectedPoint.flatMap { selected in points.first { $0.date == selected.date } }
        // All marks share these styles. Resolve them once per chart update instead of rebuilding
        // the same gradient for every vertex; segment identities and full-resolution data stay intact.
        let stops = gradient.toStops()
        let areaFill = LinearGradient(
            colors: [StrandPalette.sample(stops: stops, at: unit(averageValue)).opacity(0.28), .clear],
            startPoint: .top, endPoint: .bottom)
        let lineStroke = valueGradient
        VStack(alignment: .leading, spacing: 8) {
        if largeSelection {
            let point = currentSelection ?? points.last
            VStack(alignment: .leading, spacing: 3) {
                Text(point.map { dateFormat($0.date) } ?? "—").font(.headline)
                Text(point.map { valueFormat($0.value) } ?? "—").font(.title2.bold()).monospacedDigit()
            }
            .foregroundStyle(StrandPalette.textPrimary)
        }
        Chart {
            if let baselineValue {
                RuleMark(y: .value("Baseline", baselineValue))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(.secondary.opacity(0.45))
            }
            if showsBars {
                // Bar mode: one value-ramp-filled BarMark per (down-sampled) sample, from the baseline.
                // The line, area and point marks are all replaced. The same `displayPoints` feed it, so a
                // dense window is min/max-bucketed to the vertex budget exactly as the line is; hover, the
                // axes, the domain and accessibility are unchanged (they read the full `points`).
                ForEach(displayPoints) { p in
                    BarMark(
                        x: .value("Date", p.date),
                        y: .value("Value", p.value)
                    )
                    .foregroundStyle(lineStroke)
                    .cornerRadius(min(2, max(0, CGFloat(p.value / max(1, plotYDomain.upperBound)) * height * 0.2)))
                    .opacity(holdingBar && currentSelection != nil && currentSelection?.date != p.date ? 0.3 : 1)
                    .annotation(position: .top, spacing: 3) {
                        if showsBarValues {
                            Text(p.value.formatted(.number.precision(.fractionLength(0))))
                                .font(.system(size: 9, weight: .medium)).monospacedDigit()
                                .foregroundStyle(StrandPalette.textSecondary)
                        }
                    }
                }
                if showsHover, let selectedPoint = currentSelection {
                    RuleMark(x: .value("Date", selectedPoint.date))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(StrandPalette.textSecondary)
                }
            } else {
                if showsArea {
                    ForEach(displayPoints) { p in
                        AreaMark(
                            x: .value("Date", p.date),
                            y: .value("Value", p.value),
                            series: .value("Segment", p.segment)
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(areaFill)
                    }
                }
                ForEach(displayPoints) { p in
                    LineMark(
                        x: .value("Date", p.date),
                        y: .value("Value", p.value),
                        series: .value("Segment", p.segment)
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(lineStroke)
                }
                // 18pt dots are invisible on dense series (e.g. a 365-day year) but still cost the
                // GPU a mark each — hide them past a threshold; the line carries the data there. The gate
                // stays on the full `points.count` (≤60 is never downsampled, so displayPoints == points).
                if points.count <= 60 {
                    ForEach(displayPoints) { p in
                        PointMark(
                            x: .value("Date", p.date),
                            y: .value("Value", p.value)
                        )
                        .symbolSize(18)
                        .foregroundStyle(StrandPalette.sample(stops: stops, at: unit(p.value)))
                    }
                }
            }
        }
        // Domain drives BOTH the axis extent and the plot clip. A caller that wants a top-of-range
        // peak (and the top axis label) to clear the clip passes a `yDomain` whose upper bound sits a
        // little above the data — pure data-space headroom, so no macOS14/iOS17 plot-dimension endPadding
        // API is needed (#974). The value→color gradient still keys off `valueRange`, unchanged.
        // Bars must read from a zero baseline to be truthful: a BarMark's length is only proportional to
        // its value when 0 is in the domain. The LINE uses a data-FITTED domain (often non-zero — e.g. an
        // RHR window of ~48…61) to show variation; reusing that for bars would float every bar near full
        // height with the real differences squashed into the top. So in bar mode we drop the floor to 0
        // (or below, should a caller ever plot negatives), matching Android's zero-based BarChart. The
        // upper bound (with the caller's headroom) is unchanged, so the line's domain is untouched.
        .chartYScale(domain: plotYDomain)
        // Clip the plot to its own bounds. catmullRom interpolation overshoots past the data extremes
        // on sharp turns, and the AreaMark gradient is drawn UNCLIPPED — so on a spiky HR curve the
        // rose fill bled down the page behind the cards below the chart. Clipping the plot area bounds
        // every mark (line, area, points, overshoot) to the chart rectangle.
        .chartPlotStyle { plotArea in
            if showsBarValues { plotArea.padding(.top, 18) } else { plotArea.clipped() }
        }
        // Marks are pinned to WHOLE DAYS, not asked for by count (#2431-style label smear on Trends).
        //
        // `.automatic(desiredCount: 5)` is free to choose the stride that best fits the count, and over a
        // short window the best fit is sub-day: several marks then land inside one calendar day, the label
        // formats each to a date, and the axis prints "Sep 21" twice over itself. What the screenshot
        // shows is not crowding but DUPLICATION, which is why more room would not have helped.
        //
        // Naming the days outright makes a duplicate structurally impossible: the marks are distinct
        // start-of-day instants, so no two can format to the same date, whatever the window. The explicit
        // day-only format keeps a mark from ever printing a time as well.
        .chartXAxis {
            AxisMarks(values: axisDays) { _ in
                AxisGridLine().foregroundStyle(StrandPalette.hairline.opacity(0.4))
                AxisValueLabel(format: ChartAxisDays.labelFormat(for: axisDays))
                    .foregroundStyle(StrandPalette.textTertiary)
                    .font(StrandFont.footnote)
            }
        }
        .modifier(WorkoutTimeAxisModifier(workoutTimeAxis))
        .chartYAxis {
            if let step = yAxisStep, step > 0 {
                AxisMarks(position: .leading, values: Array(stride(from: 0.0, through: plotYDomain.upperBound, by: step))) { value in
                    if let number = value.as(Double.self), number > 0, number < plotYDomain.upperBound {
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                            .foregroundStyle(StrandPalette.textSecondary.opacity(0.45))
                    }
                    AxisValueLabel {
                        if let number = value.as(Double.self) {
                            Text(TrendChart.axisNumberLabel(number))
                                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        }
                    }
                }
            } else {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(StrandPalette.hairline.opacity(0.4))
                AxisValueLabel().foregroundStyle(StrandPalette.textTertiary)
                    .font(StrandFont.footnote)
            }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                let plot = proxy.plotRectCompat(in: geo)
                ZStack(alignment: .topLeading) {
                    if showsHover,
                       let hx = hoverX,
                       let p = nearestPoint(toX: hx, proxy: proxy, plot: plot),
                       let px = proxy.position(forX: p.date),
                       let py = proxy.position(forY: p.value) {
                        let cx = px + plot.minX
                        let cy = py + plot.minY
                        let color = StrandPalette.sample(stops: gradient.toStops(), at: unit(p.value))

                        // Vertical crosshair at the nearest x.
                        CrosshairRule(x: cx, height: geo.size.height)

                        // Highlighted dot on the line.
                        HighlightDot(color: color)
                            .position(x: cx, y: cy)

                        // Tooltip near the point, kept in bounds.
                        PositionedTooltip(
                            anchor: CGPoint(x: cx, y: cy),
                            container: geo.size,
                            tooltip: ChartTooltip(
                                value: valueFormat(p.value),
                                label: dateFormat(p.date),
                                accent: color
                            )
                        )
                    }

                    // "Now" end-cap on the latest point (#458). Positioned with the SAME proxy mapping the
                    // line uses (position(forX:/forY:) + plot origin), so it lands exactly on the curve —
                    // not via a sibling overlay guessing the axis insets, which floated it left/below.
                    if !showsBars, let capColor = nowCapColor, let last = points.last,
                       let px = proxy.position(forX: last.date),
                       let py = proxy.position(forY: last.value) {
                        NowCapDot(color: capColor)
                            .position(x: px + plot.minX, y: py + plot.minY)
                            .allowsHitTesting(false)
                    }
                }
                .animation(StrandMotion.fade, value: hoverX)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard showsHover, showsBars else { return }
                        let x = min(max(value.location.x, plot.minX), plot.maxX)
                        selectedPoint = nearestPoint(toX: x, proxy: proxy, plot: plot)
                        holdingBar = true
                        hoverX = largeSelection ? nil : x
                    }
                    .onEnded { _ in holdingBar = false; hoverX = nil },
                    including: showsHover && showsBars ? .all : .none)
                .onContinuousHover(coordinateSpace: .local) { phase in
                    guard showsHover else { return }
                    // Update the hover position in a NON-animating transaction. Otherwise entering or
                    // leaving the chart flips hoverX inside an animated context, the body re-evaluates,
                    // and SwiftUI Charts re-runs the line's draw-on animation — flickering the curve to a
                    // flat baseline and back as the cursor crosses the plot edge (#104). The crosshair's
                    // own fade is the overlay's .animation(value: hoverX) above and is unaffected by this.
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        switch phase {
                        case .active(let location): hoverX = location.x
                        case .ended: hoverX = nil
                        }
                    }
                }
            }
        }
        .frame(height: height)
        // NOTE: no outer `.clipped()` here. The PLOT is already clipped to its own bounds by
        // `.chartPlotStyle { plotArea.clipped() }` above (that's what contains the catmullRom overshoot +
        // the unclipped AreaMark bleed). An additional clip on the WHOLE chart also cropped the axis-label
        // gutter — cutting the top y-axis value (e.g. "90") in half and clipping the first/last x-axis
        // labels ("Apr 19"…"May") at the frame edges (#1019). Dropping it lets Swift Charts render the
        // reserved label regions in full; the marks stay contained by the plot clip, so nothing bleeds.
        // Collapse the Charts marks (line/area/points) into ONE meaningful VoiceOver element instead
        // of letting VoiceOver walk raw per-mark axis values with no series context. The decorative
        // stacked under-glow copy (showsHover:false, no label) is hidden so the same series isn't
        // double-announced; the crisp interactive copy passes showsHover:true (default) and speaks.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel.map(Text.init) ?? Text("Trend", bundle: .module))
        .accessibilityValue(Text(a11ySummary))
        .accessibilityHidden(!showsHover && accessibilityLabel == nil)
        }
        .onChange(of: points.map(\.date)) { _ in
            selectedPoint = nil
            holdingBar = false
            hoverX = nil
        }
    }
}

// MARK: - Bars from readings (pure)

/// The bars a series becomes: one per reading while they fit, else one per stretch of time holding the
/// average of its readings. A stretch with no reading stays nil, so a gap is drawn as a gap.
struct TrendSlots: Equatable {
    /// The most bars that still read as bars across a phone.
    static let limit = 40

    let start: Date
    let span: TimeInterval
    let values: [Double?]
    /// The line segment each slot belongs to, so a line can break where the caller's series does.
    let segments: [String]

    /// Changes when the series starts, ends or grows. A cheap stand-in for comparing every date.
    var ends: [Double] { [start.timeIntervalSince1970, span, Double(values.count)] }

    /// - Parameter points: sorted by date.
    init(_ points: [TrendPoint], window: ClosedRange<Date>? = nil, limit: Int = TrendSlots.limit) {
        guard let first = points.first, let last = points.last else {
            start = window?.lowerBound ?? .distantPast
            span = 0
            values = []
            segments = []
            return
        }
        start = window?.lowerBound ?? first.date
        span = max(0, (window?.upperBound ?? last.date).timeIntervalSince(start))
        let gaps = zip(points.dropFirst(), points).map { $0.date.timeIntervalSince($1.date) }.filter { $0 > 0 }.sorted()
        guard span > 0, let usual = gaps.isEmpty ? nil : gaps[gaps.count / 2] else {
            values = [last.value]
            segments = [last.segment]
            return
        }
        let count = min(limit, max(2, Int((span / usual).rounded()) + 1))
        var sums = Array(repeating: 0.0, count: count), n = Array(repeating: 0, count: count)
        var ids = Array(repeating: "", count: count)
        for p in points {
            let i = Self.index(p.date, start: start, span: span, count: count)
            sums[i] += p.value
            n[i] += 1
            ids[i] = p.segment
        }
        values = zip(sums, n).map { $1 > 0 ? $0 / Double($1) : nil }
        segments = ids
    }

    private static func index(_ date: Date, start: Date, span: TimeInterval, count: Int) -> Int {
        guard span > 0, count > 1 else { return 0 }
        return min(count - 1, max(0, Int((date.timeIntervalSince(start) / span * Double(count - 1)).rounded())))
    }

    func index(of date: Date) -> Int { Self.index(date, start: start, span: span, count: values.count) }

    /// How far along the axis a date sits, 0...1.
    func share(of date: Date) -> Double {
        span > 0 ? min(1, max(0, date.timeIntervalSince(start) / span)) : 0.5
    }

    func barWidth(in width: CGFloat) -> CGFloat {
        let n = CGFloat(max(1, values.count)), gap: CGFloat = n <= 8 ? 8 : n <= 16 ? 5 : 2.5
        return min(58, max(1.5, (width - gap * (n - 1)) / n))
    }
}

// MARK: - Chart downsampling (pure)
//
// Reduces a dense point series to roughly the plot's pixel width BEFORE it reaches Swift Charts, so the
// GPU draws ~one vertex per pixel instead of hundreds it can't resolve. Uses MIN/MAX-per-bucket: each
// bucket contributes its lowest and highest sample (in time order), so every visible peak and trough
// survives and the rendered envelope is identical at normal chart widths. First and last points are
// always kept so the line spans the full domain. Pure + deterministic — same input → same output.

public enum ChartDownsample {
    /// Above this many points we downsample; at or below it the series is passed through untouched (so
    /// the common 7/30/90-day trends and the ≤60-point dotted series are byte-for-byte unchanged).
    public static let markThreshold = 120
    /// Target drawn-vertex budget — a touch above a typical ~360pt plot so the line stays crisp.
    public static let targetVertices = 400

    /// Min/max-bucketed copy of `points` when it exceeds `threshold`, else `points` unchanged.
    /// Assumes `points` is already sorted by date (both chart callers sort in their init).
    public static func minMaxBucketed(_ points: [TrendPoint], threshold: Int, targetCount: Int) -> [TrendPoint] {
        minMaxBucketed(points, threshold: threshold, targetCount: targetCount,
                       date: { $0.date }, value: { $0.value })
    }

    /// Generic form of the same algorithm, keyed by caller-supplied `date`/`value` accessors instead of
    /// `TrendPoint`'s own properties. `ChartDownsample` used to be internal-by-default and `TrendPoint`-only,
    /// so a chart type living outside this package (an app-target screen) couldn't call it and instead
    /// hand-duplicated the algorithm for its own point type (see `CompareView.Model.minMaxBucketed`, which
    /// predates this generic form and documents the mirroring). This overload is `public` and generic so
    /// new app-target chart types can share the ONE implementation instead of adding a third copy.
    /// Pure + deterministic; identical behaviour to the `TrendPoint` overload when `date`/`value` project
    /// the same fields it does.
    public static func minMaxBucketed<Point>(
        _ points: [Point],
        threshold: Int,
        targetCount: Int,
        date: (Point) -> Date,
        value: (Point) -> Double
    ) -> [Point] {
        let n = points.count
        guard n > threshold, n > 2, targetCount >= 4 else { return points }

        // Reserve the first and last; bucket the interior. Each bucket yields up to 2 vertices (min+max),
        // so aim for ~targetCount/2 buckets to land near the vertex budget.
        let first = points[0]
        let last = points[n - 1]
        let interior = n - 2
        let bucketCount = max(1, (targetCount - 2) / 2)
        guard bucketCount < interior else { return points }

        var out: [Point] = []
        out.reserveCapacity(targetCount)
        out.append(first)

        var lastEmittedDate = date(first)
        for b in 0..<bucketCount {
            // Interior indices [1 ... n-2] split into `bucketCount` contiguous ranges.
            let lo = 1 + (b * interior) / bucketCount
            let hi = 1 + ((b + 1) * interior) / bucketCount // exclusive
            guard lo < hi else { continue }

            // Find the min-value and max-value samples in this bucket.
            var minIdx = lo, maxIdx = lo
            var i = lo + 1
            while i < hi {
                if value(points[i]) < value(points[minIdx]) { minIdx = i }
                if value(points[i]) > value(points[maxIdx]) { maxIdx = i }
                i += 1
            }

            // Emit the two extremes in chronological order, skipping duplicates (monotone bucket → one
            // point) and any whose date would not advance (keeps `id: Date` unique for ForEach).
            let lowFirst = minIdx <= maxIdx
            let aIdx = lowFirst ? minIdx : maxIdx
            let bIdx = lowFirst ? maxIdx : minIdx
            for idx in [aIdx, bIdx] {
                let p = points[idx]
                let d = date(p)
                if d > lastEmittedDate {
                    out.append(p)
                    lastEmittedDate = d
                }
            }
        }

        if date(last) > lastEmittedDate { out.append(last) }
        return out
    }
}

// MARK: - Gradient → stops bridge

extension Gradient {
    /// Reconstruct ordered stops from a Gradient. SwiftUI does not expose `.stops`
    /// directly on all paths, so we use the public `stops` mirror when present.
    func toStops() -> [Gradient.Stop] {
        // `Gradient.stops` is public on macOS 13+; expose for our sampler.
        self.stops
    }
}

#if DEBUG
private func sampleTrend(days: Int, base: Double, swing: Double) -> [TrendPoint] {
    let cal = Calendar.current
    let today = Date()
    return (0..<days).map { i in
        let date = cal.date(byAdding: .day, value: -(days - 1 - i), to: today)!
        let v = base + swing * sin(Double(i) / 3.0) + Double((i * 17) % 9) - 4
        return TrendPoint(date: date, value: max(0, v))
    }
}

#Preview("TrendChart — recovery") {
    VStack(alignment: .leading, spacing: 12) {
        Text("Recovery — 30 days").strandOverline()
        Text("Hover the line: crosshair + dot + date/value tooltip.")
            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
        TrendChart(points: sampleTrend(days: 30, base: 62, swing: 22))
    }
    .padding(28)
    .frame(width: 720, height: 340)
    .background(StrandPalette.surfaceBase)
    .preferredColorScheme(.dark)
}

#Preview("TrendChart — HRV") {
    VStack(alignment: .leading, spacing: 12) {
        Text("HRV (ms) — 30 days").strandOverline()
        Text("Hover to read each day's HRV in ms.")
            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
        TrendChart(
            points: sampleTrend(days: 30, base: 58, swing: 14),
            gradient: StrandPalette.recoveryGradient,
            valueRange: 20...100,
            showsArea: true,
            valueFormat: { "\(Int($0.rounded())) ms" }
        )
    }
    .padding(28)
    .frame(width: 720, height: 340)
    .background(StrandPalette.surfaceBase)
    .preferredColorScheme(.dark)
}
#endif
#endif
