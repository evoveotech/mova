import SwiftUI
import StrandDesign

// MARK: - MOVA Deep timeline: thick bars that can be pinched down to the second

extension Repository.TimelineMetric {
    var hue: NeoHue {
        switch self {
        case .hr:                    return .heart
        case .hrv:                   return .charge
        case .spo2:                  return .oxygen
        case .skinTemp:              return .warm
        case .respiration:           return .breath
        case .motion, .ouraMovement: return .effort
        case .bandSleepState:        return .rest
        }
    }

    var symbol: String {
        switch self {
        case .hr:             return "heart"
        case .hrv:            return "waveform.path.ecg"
        case .spo2:           return "drop"
        case .skinTemp:       return "thermometer.medium"
        case .respiration:    return "lungs"
        case .motion:         return "figure.walk"
        case .bandSleepState: return "moon"
        case .ouraMovement:   return "bolt"
        }
    }
}

struct TimelineBar {
    let slot: Int
    var low: Double
    var high: Double
}

enum TimelineMath {
    /// Friendly slot lengths, so a small pinch or a drag keeps the bars it has.
    static let steps = [1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600, 7200, 10_800]

    static func step(for window: ClosedRange<Date>) -> Int {
        let span = window.upperBound.timeIntervalSince(window.lowerBound)
        return steps.first { Double($0) * 46 >= span } ?? 10_800
    }

    /// Slots are counted from a fixed moment, so panning slides the bars instead of reshuffling them.
    static func bars(_ points: [TrendPoint], step: Int) -> [TimelineBar] {
        var out: [TimelineBar] = []
        for p in points where p.value.isFinite {
            let slot = Int((p.date.timeIntervalSince1970 / Double(step)).rounded(.down))
            if let last = out.indices.last, out[last].slot == slot {
                out[last].low = min(out[last].low, p.value)
                out[last].high = max(out[last].high, p.value)
            } else {
                out.append(TimelineBar(slot: slot, low: p.value, high: p.value))
            }
        }
        return out
    }

    static func nearest(_ date: Date, in points: [TrendPoint]) -> TrendPoint? {
        guard !points.isEmpty else { return nil }
        var lo = 0, hi = points.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if points[mid].date < date { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0 else { return points[0] }
        guard lo < points.count else { return points[points.count - 1] }
        return date.timeIntervalSince(points[lo - 1].date) <= points[lo].date.timeIntervalSince(date) ? points[lo - 1] : points[lo]
    }

    /// Two to five round values for the axis at the right.
    static func ticks(_ range: ClosedRange<Double>) -> [Double] {
        let span = range.upperBound - range.lowerBound
        guard span > 0, span.isFinite else { return [] }
        let rough = span / 3, power = pow(10, floor(log10(rough)))
        let step = [1.0, 2, 5, 10].map { $0 * power }.first { $0 >= rough } ?? rough
        return Array(stride(from: ceil(range.lowerBound / step) * step, through: range.upperBound, by: step).prefix(6))
    }
}

/// The graph itself. A gesture moves only this view; the page hears about it when the window has moved far
/// enough to need other data, and when the fingers lift.
struct TimelineGraph: View {
    let points: [TrendPoint]
    /// Goes up with every read, so new data regroups even when it is as long as the old.
    let version: Int
    let hue: NeoHue
    let day: ClosedRange<Date>
    let bounds: ClosedRange<Date>
    @Binding var window: ClosedRange<Date>?
    let sleep: OverviewHRChart.SleepSpan?
    let workouts: [OverviewHRChart.WorkoutSpan]
    let unit: String
    let format: (Double) -> String
    let spoken: String

    @State private var live: ClosedRange<Date>?
    @State private var anchor: ClosedRange<Date>?
    @State private var bars: [TimelineBar] = []
    @State private var barStep = 60
    @State private var scale: ClosedRange<Double> = 0...1
    @State private var reading: TrendPoint?
    @GestureState private var moving = false
    @GestureState private var pinching = false
    @GestureState private var holding = false

    private static let axisWidth: CGFloat = 40
    private static let foot: CGFloat = 26
    private static let head: CGFloat = 44

    private struct GroupKey: Equatable { let step: Int, version: Int, unit: String }
    private struct MoveKey: Equatable { let step: Int, place: Int }

    private var domain: ClosedRange<Date> { live ?? window ?? day }

    /// Changes when the window has moved by a quarter of itself, or needs bars of another length.
    private var moveKey: MoveKey? {
        live.map { w in
            let span = w.upperBound.timeIntervalSince(w.lowerBound)
            return MoveKey(step: TimelineMath.step(for: w), place: Int(w.lowerBound.timeIntervalSince1970 / max(1, span / 4)))
        }
    }

    var body: some View {
        GeometryReader { geo in
            let plot = max(1, geo.size.width - Self.axisWidth)
            Canvas { ctx, size in draw(&ctx, size, plot) }
                .contentShape(Rectangle())
                .gesture(hold(plot))
                .simultaneousGesture(pinch)
                .simultaneousGesture(drag(plot), including: reading == nil ? .all : .subviews)
                .simultaneousGesture(TapGesture(count: 2).onEnded { reset() })
        }
        .frame(height: 262)
        .onChange(of: GroupKey(step: TimelineMath.step(for: domain), version: version, unit: unit), initial: true) { _, key in
            bars = TimelineMath.bars(points, step: key.step)
            barStep = key.step
            let low = bars.map(\.low).min() ?? 0, high = bars.map(\.high).max() ?? 1
            let pad = max((high - low) * 0.06, high == low ? 1 : 0)
            scale = (low - pad)...(high + pad)
        }
        .onChange(of: moveKey) { _, key in if key != nil, window != live { window = live } }
        .onChange(of: moving || pinching) { _, active in if !active { settle() } }
        .onChange(of: holding) { _, active in if !active { reading = nil } }
        .accessibilityElement()
        .accessibilityLabel(Text(spoken))
        .accessibilityAction(named: "Zoom in") { zoom(2) }
        .accessibilityAction(named: "Zoom out") { zoom(0.5) }
        .accessibilityAction(named: "Earlier") { shift(-0.5) }
        .accessibilityAction(named: "Later") { shift(0.5) }
    }

    // MARK: Moving

    private func drag(_ plot: CGFloat) -> some Gesture {
        // Starts past the 8 points a hold allows, so reading a moment never also slides the day (#1342).
        DragGesture(minimumDistance: 10)
            .updating($moving) { _, state, _ in state = true }
            .onChanged { value in
                guard !pinching, reading == nil else { return }
                if anchor == nil {
                    // An up or down drag is the page scrolling.
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    anchor = domain
                }
                guard let base = anchor else { return }
                let span = base.upperBound.timeIntervalSince(base.lowerBound)
                live = OverviewHRChart.panned(base, deltaSeconds: -Double(value.translation.width / plot) * span, bounds: bounds)
            }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .updating($pinching) { _, state, _ in state = true }
            .onChanged { value in
                let base = anchor ?? domain
                if anchor == nil { anchor = base }
                live = OverviewHRChart.zoomed(base, scale: Double(value.magnification),
                                              anchorFraction: Double(value.startAnchor.x), bounds: bounds)
            }
    }

    private func hold(_ plot: CGFloat) -> some Gesture {
        LongPressGesture(minimumDuration: 0.25, maximumDistance: 8)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
            .updating($holding) { value, state, _ in if case .second(true, _) = value { state = true } }
            .onChanged { value in
                guard case .second(true, let touch?) = value else { return }
                let w = domain, share = Double(min(1, max(0, touch.location.x / plot)))
                let at = w.lowerBound.addingTimeInterval(share * w.upperBound.timeIntervalSince(w.lowerBound))
                guard let next = TimelineMath.nearest(at, in: points), w.contains(next.date) else { return }
                if reading == nil { StrandHaptic.selection.play() }
                if reading?.date != next.date { reading = next }
            }
    }

    private func settle() {
        guard let done = live else { anchor = nil; return }
        window = kept(done)
        live = nil
        anchor = nil
    }

    /// The whole day again is no zoom at all.
    private func kept(_ w: ClosedRange<Date>) -> ClosedRange<Date>? {
        let span = w.upperBound.timeIntervalSince(w.lowerBound)
        if span >= bounds.upperBound.timeIntervalSince(bounds.lowerBound) - 1 { return nil }
        let same = abs(w.lowerBound.timeIntervalSince(day.lowerBound)) < 1 && abs(w.upperBound.timeIntervalSince(day.upperBound)) < 1
        return same ? nil : w
    }

    private func reset() {
        live = nil
        anchor = nil
        if window != nil { window = nil }
    }

    private func zoom(_ by: Double) { window = kept(OverviewHRChart.zoomed(domain, scale: by, anchorFraction: 0.5, bounds: bounds)) }

    private func shift(_ by: Double) {
        let w = domain
        window = kept(OverviewHRChart.panned(w, deltaSeconds: by * w.upperBound.timeIntervalSince(w.lowerBound), bounds: bounds))
    }

    // MARK: Drawing

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ plot: CGFloat) {
        let w = domain, from = w.lowerBound.timeIntervalSince1970, span = w.upperBound.timeIntervalSince(w.lowerBound)
        guard span > 0 else { return }
        let base = size.height - Self.foot, room = base - Self.head - 6
        func x(_ t: Double) -> CGFloat { CGFloat((t - from) / span) * plot }
        func y(_ v: Double) -> CGFloat { Self.head + room * (1 - NeoGraph.fraction(v, in: scale)) }

        var inside = ctx
        inside.clip(to: Path(CGRect(x: 0, y: 0, width: plot, height: size.height)))

        var night: ClosedRange<Double>?
        if let sleep, sleep.end > w.lowerBound, sleep.start < w.upperBound, sleep.end > sleep.start {
            let start = sleep.start.timeIntervalSince1970, end = sleep.end.timeIntervalSince1970
            night = start...end
            let left = max(0, x(start)), right = min(plot, x(end))
            inside.fill(Path(roundedRect: CGRect(x: left, y: 0, width: max(2, right - left), height: base), cornerRadius: 20,
                             style: .continuous), with: .color(NeoHue.rest.mid))
            let middle = (left + right) / 2
            let name = ctx.resolve(Text("Sleep").font(.system(size: 13, weight: .semibold)).foregroundColor(StrandPalette.textPrimary))
            if right - left > name.measure(in: size).width + 12 {
                inside.draw(name, at: CGPoint(x: middle, y: 16))
                if let label = sleep.label {
                    inside.draw(Text(label).font(.system(size: 12, weight: .semibold)).foregroundColor(StrandPalette.textPrimary),
                                at: CGPoint(x: middle, y: 32))
                }
            }
        }
        for workout in workouts where workout.end >= w.lowerBound && workout.start <= w.upperBound {
            let left = x(workout.start.timeIntervalSince1970), right = x(workout.end.timeIntervalSince1970)
            let wide = max(8, right - left)
            inside.fill(Path(roundedRect: CGRect(x: left, y: Self.head, width: wide, height: base - Self.head),
                             cornerRadius: min(10, wide / 2)), with: .color(NeoStyle.trackOnHue))
        }

        let slot = plot * CGFloat(Double(barStep) / span), wide = min(18, max(2, slot * 0.72))
        let first = Int(from / Double(barStep)) - 1, last = Int((from + span) / Double(barStep)) + 1
        let shown = bars.filter { $0.slot >= first && $0.slot <= last }
        let peak = shown.map(\.high).max(), held = reading.map { Int(($0.date.timeIntervalSince1970 / Double(barStep)).rounded(.down)) }
        for bar in shown {
            let start = Double(bar.slot) * Double(barStep), middle = x(start) + slot / 2
            let top = y(bar.high), tall = max(wide, y(bar.low) - top)
            let asleep = night?.contains(start + Double(barStep) / 2) ?? false
            let strong = held.map { $0 == bar.slot } ?? (asleep || bar.high == peak || bar.slot == shown.last?.slot)
            let color = asleep ? NeoHue.rest.strong : hue.strong
            inside.fill(Path(roundedRect: CGRect(x: middle - wide / 2, y: min(top, base - tall), width: wide, height: tall),
                             cornerRadius: wide / 2), with: .color(color.opacity(strong ? 1 : 0.55)))
        }

        for workout in workouts where workout.end >= w.lowerBound && workout.start <= w.upperBound {
            let middle = (x(workout.start.timeIntervalSince1970) + x(workout.end.timeIntervalSince1970)) / 2
            let at = min(plot - 18, max(18, middle))
            ctx.fill(Path(ellipseIn: CGRect(x: at - 18, y: 2, width: 36, height: 36)), with: .color(NeoHue.effort.solid))
            ctx.draw(Text(Image(systemName: workout.symbol)).font(.system(size: 16, weight: .semibold)).foregroundColor(.white),
                     at: CGPoint(x: at, y: 20))
        }

        if !shown.isEmpty {
            for value in TimelineMath.ticks(scale) {
                let words = ctx.resolve(Text(format(value)).font(.system(size: 12, weight: .semibold))
                    .foregroundColor(StrandPalette.textSecondary))
                let half = min(Self.axisWidth, words.measure(in: size).width) / 2
                ctx.draw(words, in: CGRect(x: size.width - half * 2, y: y(value) - 8, width: half * 2, height: 16))
            }
        }
        let clock = AppClock.hourMinuteFormatter()
        var free: CGFloat = 0
        for tick in chartTimeTicks(start: w.lowerBound, end: w.upperBound, deepZoom: true) {
            let words = ctx.resolve(Text(clock.string(from: tick)).font(.system(size: 12, weight: .semibold))
                .foregroundColor(StrandPalette.textSecondary))
            let half = words.measure(in: size).width / 2
            let at = min(size.width - half, max(half, x(tick.timeIntervalSince1970)))
            guard at - half >= free else { continue }
            ctx.draw(words, at: CGPoint(x: at, y: size.height - 9))
            free = at + half + 14
        }

        if let reading {
            let text = String(localized: "\(format(reading.value))\(unit) at \(Self.second.string(from: reading.date))")
            let words = ctx.resolve(Text(text).font(.system(size: 13, weight: .semibold)).foregroundColor(StrandPalette.surfaceRaised))
            let across = words.measure(in: size).width + 24, at = x(reading.date.timeIntervalSince1970)
            let left = min(size.width - across, max(0, at - across / 2))
            ctx.fill(Path(CGRect(x: at - 1, y: 30, width: 2, height: base - 30)), with: .color(StrandPalette.textPrimary.opacity(0.35)))
            ctx.fill(Path(roundedRect: CGRect(x: left, y: 0, width: across, height: 30), cornerRadius: 15),
                     with: .color(StrandPalette.textPrimary))
            ctx.draw(words, at: CGPoint(x: left + across / 2, y: 15))
        }
    }

    private static var second: DateFormatter { AppClock.uses24Hour ? twentyFour : twelve }
    private static let twentyFour = formatter("HH:mm:ss")
    private static let twelve = formatter("h:mm:ss a")
    private static func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = pattern
        return f
    }
}

/// Which day is on show, with a step either way.
struct TimelineDays: View {
    let title: String
    let atLatest: Bool
    var previous: LocalizedStringKey = "Previous day"
    var next: LocalizedStringKey = "Next day"
    let step: (Int) -> Void

    var body: some View {
        HStack {
            arrow("chevron.left", previous, off: false) { step(-1) }
            Spacer(minLength: MovaMetrics.space2)
            Text(title).font(NeoStyle.cardTitle).monospacedDigit().foregroundStyle(StrandPalette.textPrimary)
                .multilineTextAlignment(.center)
            Spacer(minLength: MovaMetrics.space2)
            arrow("chevron.right", next, off: atLatest) { step(1) }
        }
        .padding(6)
        .background(StrandPalette.surfaceRaised, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func arrow(_ symbol: String, _ label: LocalizedStringKey, off: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                .foregroundStyle(StrandPalette.textPrimary.opacity(off ? 0.35 : 1))
                .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                .background(NeoStyle.track.opacity(off ? 0.5 : 1), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(off)
        .accessibilityLabel(label)
    }
}

struct TimelineTracks: View {
    let chosen: Repository.TimelineMetric
    let pick: (Repository.TimelineMetric) -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let across = textSize > .xLarge ? 2 : 4
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: across), spacing: 8) {
            ForEach(Repository.TimelineMetric.allCases) { metric in
                let on = metric == chosen
                Button {
                    guard !on else { return }
                    StrandHaptic.selection.play()
                    pick(metric)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: metric.symbol).font(.system(size: 19, weight: .semibold))
                        Spacer(minLength: 0)
                        Text(metric.title).font(NeoStyle.noteStrong).multilineTextAlignment(.center)
                            .lineLimit(3).minimumScaleFactor(0.75)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(on ? Color.white : StrandPalette.textPrimary)
                    .padding(.horizontal, 4).padding(.vertical, 12)
                    .frame(maxWidth: .infinity, minHeight: 76, maxHeight: .infinity)
                    .background(on ? metric.hue.solid : StrandPalette.surfaceRaised,
                                in: RoundedRectangle(cornerRadius: NeoStyle.factRadius, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: NeoStyle.factRadius, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// While zoomed in: what is on show, the way back out, and where it sits in the whole day.
struct TimelineUpClose: View {
    let title: String
    let detail: String
    let spans: [NeoCapsules.Span?]
    let hue: NeoHue
    let window: ClosedRange<Date>
    let day: ClosedRange<Date>
    let reset: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            NeoSectionTitle("Up close")
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                InsightsRow(spacing: MovaMetrics.space3) {
                    VStack(alignment: .leading, spacing: 1) {
                        InsightsText(title, font: NeoStyle.name, color: StrandPalette.textPrimary)
                        InsightsText(String(localized: "\(detail). Drag to pan, hold to read."))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button(action: reset) {
                        Text("Reset").font(NeoStyle.button).foregroundStyle(StrandPalette.textPrimary)
                            .padding(.horizontal, 18).frame(minHeight: NeoStyle.minHitTarget)
                            .background(NeoStyle.track, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                if spans.contains(where: { $0 != nil }) {
                    NeoCapsules(spans, hue: hue, height: 72,
                                  accessibilityLabel: String(localized: "The whole day, with this part marked"))
                        .background { marker }
                }
            }
            .neoBlock()
        }
    }

    private var marker: some View {
        GeometryReader { geo in
            let length = day.upperBound.timeIntervalSince(day.lowerBound)
            let from = max(0, window.lowerBound.timeIntervalSince(day.lowerBound) / length)
            let to = min(1, window.upperBound.timeIntervalSince(day.lowerBound) / length)
            if to > from {
                let wide = max(10, geo.size.width * (to - from))
                RoundedRectangle(cornerRadius: min(12, wide / 2), style: .continuous).fill(NeoStyle.track)
                    .frame(width: wide)
                    .offset(x: min(geo.size.width - wide, geo.size.width * from))
            }
        }
    }
}
