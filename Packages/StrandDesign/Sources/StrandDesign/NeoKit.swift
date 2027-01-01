import SwiftUI

// MARK: - MOVA kit
//
// The building blocks of the iPhone pages: a coloured block per reading, solid score tiles, and one family
// of thick, rounded graphs. Every graph is a single still drawing, so a page full of them scrolls as one.
// Nothing here reads data: callers pass the figures they already show elsewhere.

/// One reading's colour in three strengths. `strong` is the mark, `mid` the older marks, `pale` the block.
public enum NeoHue: String, CaseIterable, Sendable {
    case charge, effort, rest, heart, oxygen, breath, warm, plain

    public var strong: Color {
        switch self {
        case .charge: return Color(light: "#2F7DE1", dark: "#5AA9FF")
        case .effort: return Color(light: "#D9682A", dark: "#FF9057")
        case .rest:   return Color(light: "#6A57D5", dark: "#A89BF7")
        case .heart:  return Color(light: "#D93A60", dark: "#FF7E9B")
        case .oxygen: return Color(light: "#1E86C4", dark: "#63BDF2")
        case .breath: return Color(light: "#7A5BC7", dark: "#BD9FF5")
        case .warm:   return Color(light: "#B9770E", dark: "#F2BE55")
        case .plain:  return StrandPalette.textPrimary
        }
    }

    public var mid: Color {
        switch self {
        case .charge: return Color(light: "#A9CBF8", dark: "#35609A")
        case .effort: return Color(light: "#F6B48E", dark: "#91502F")
        case .rest:   return Color(light: "#BDB0F3", dark: "#5C50A0")
        case .heart:  return Color(light: "#F5A3B5", dark: "#94405A")
        case .oxygen: return Color(light: "#97CDEF", dark: "#2F6C93")
        case .breath: return Color(light: "#C6B0EC", dark: "#674E96")
        case .warm:   return Color(light: "#EFC766", dark: "#86662A")
        case .plain:  return Color(light: "#C3C8D2", dark: "#565D6C")
        }
    }

    public var pale: Color {
        switch self {
        case .charge: return Color(light: "#D8E8FF", dark: "#1F2E47")
        case .effort: return Color(light: "#FFE0CC", dark: "#43291D")
        case .rest:   return Color(light: "#E4DDFF", dark: "#2E2950")
        case .heart:  return Color(light: "#FFD9E1", dark: "#45222E")
        case .oxygen: return Color(light: "#CFEAFC", dark: "#1B3448")
        case .breath: return Color(light: "#EADFFB", dark: "#36294D")
        case .warm:   return Color(light: "#FFEBB5", dark: "#40331A")
        case .plain:  return StrandPalette.surfaceRaised
        }
    }

    /// The solid tile's fill. Fixed in both themes, so white text on it always reads.
    public var solid: Color {
        switch self {
        case .charge: return Color(hex: "#2B74D2")
        case .effort: return Color(hex: "#C65A20")
        case .rest:   return Color(hex: "#6A57D5")
        case .heart:  return Color(hex: "#D2355B")
        case .oxygen: return Color(hex: "#1A79B2")
        case .breath: return Color(hex: "#7A5BC7")
        case .warm:   return Color(hex: "#96600A")
        case .plain:  return Color(hex: "#3A404C")
        }
    }
}

public extension NeoStyle {
    static let blockRadius: CGFloat = 28
    static let readingRadius: CGFloat = 26
    static let factRadius: CGFloat = 22
    static let blockPadding: CGFloat = 18
    /// The empty part of a bar, and hairlines between rows, on a white block.
    static let track = Color(light: "#E7E9EF", dark: "#3A404C")
    /// The empty part of a bar on a coloured block.
    static let trackOnHue = Color(light: "#FFFFFF", dark: "#12151B")
    // Spec 024 — the Apple Health/Fitness weights: semibold titles, bold (not
    // heavy) numerals, and the unit lighter than its number.
    static let sectionTitle = Font.system(.title3, weight: .semibold)
    static let heroNumber = Font.system(size: 56, weight: .bold)
    static let blockNumber = Font.system(.largeTitle, weight: .bold)
    static let tileNumber = Font.system(.title, weight: .bold)
    static let factNumber = Font.system(.title2, weight: .bold)
    static let unit = Font.system(.footnote, weight: .semibold)
    static let name = Font.system(.subheadline, weight: .semibold)
    static let caption = Font.system(.footnote)
}

// MARK: - Blocks and text

public extension View {
    /// A solid coloured block. `.plain` is the ordinary white (or raised, in dark) card.
    func neoBlock(_ hue: NeoHue = .plain, radius: CGFloat = NeoStyle.blockRadius,
                    padding: CGFloat = NeoStyle.blockPadding) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hue.pale, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// A section's title, with an optional quiet note or control at the right.
public struct NeoSectionTitle<Trailing: View>: View {
    let title: LocalizedStringKey
    let trailing: Trailing

    public init(_ title: LocalizedStringKey, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(NeoStyle.sectionTitle).foregroundStyle(StrandPalette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: MovaMetrics.space2)
            trailing.font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
        }
        .padding(.horizontal, MovaMetrics.space1)
        .padding(.top, MovaMetrics.space3)
    }
}

public extension NeoSectionTitle where Trailing == EmptyView {
    init(_ title: LocalizedStringKey) { self.init(title) { EmptyView() } }
}

public extension NeoSectionTitle where Trailing == Text {
    init(_ title: LocalizedStringKey, note: String) { self.init(title) { Text(note) } }
}

/// A big number with its unit. A missing value shows a dash, never a zero.
public struct NeoNumber: View {
    let value: String?
    let unit: String?
    let font: Font

    public init(_ value: String?, unit: String? = nil, font: Font = NeoStyle.blockNumber) {
        self.value = value
        self.unit = unit
        self.font = font
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value ?? "–").font(font).monospacedDigit()
            if let unit, !unit.isEmpty, value != nil { Text(unit).font(NeoStyle.unit) }
        }
        .foregroundStyle(StrandPalette.textPrimary)
        .lineLimit(1)
        .minimumScaleFactor(0.5)
    }
}

/// One reading on its own coloured block: name, number, a small graph, and a line saying what it means.
public struct NeoReadingTile<Art: View>: View {
    let title: LocalizedStringKey
    let value: String?
    let unit: String?
    let note: String
    let hue: NeoHue
    let art: Art

    public init(_ title: LocalizedStringKey, value: String?, unit: String? = nil, note: String, hue: NeoHue,
                @ViewBuilder art: () -> Art) {
        self.title = title
        self.value = value
        self.unit = unit
        self.note = note
        self.hue = hue
        self.art = art()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7)
            NeoNumber(value, unit: unit, font: NeoStyle.tileNumber)
            Spacer(minLength: MovaMetrics.space2)
            art
            Text(note).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                .lineLimit(2).minimumScaleFactor(0.8)
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, minHeight: 114, alignment: .leading)
        .neoBlock(hue, radius: NeoStyle.readingRadius, padding: 15)
        .accessibilityElement(children: .combine)
    }
}

public extension NeoReadingTile where Art == EmptyView {
    init(_ title: LocalizedStringKey, value: String?, unit: String? = nil, note: String, hue: NeoHue) {
        self.init(title, value: value, unit: unit, note: note, hue: hue) { EmptyView() }
    }
}

/// A small name-and-number tile.
public struct NeoFact: View {
    let title: LocalizedStringKey
    let value: String?
    let unit: String?
    let hue: NeoHue

    public init(_ title: LocalizedStringKey, value: String?, unit: String? = nil, hue: NeoHue = .plain) {
        self.title = title
        self.value = value
        self.unit = unit
        self.hue = hue
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.7)
            NeoNumber(value, unit: unit, font: NeoStyle.factNumber)
        }
        .neoBlock(hue, radius: NeoStyle.factRadius, padding: 14)
        .accessibilityElement(children: .combine)
    }
}

/// A headline score: white on its solid colour.
public struct NeoScoreTile: View {
    let title: LocalizedStringKey
    let value: String?
    let note: String
    let hue: NeoHue

    let pendingIcon: String?
    let progress: (completed: Int, total: Int)?
    let carried: Bool
    /// Spoken in place of the pending icon/ticks (which are decorative); nil leaves the visible text as is.
    let pendingSpoken: String?

    public init(_ title: LocalizedStringKey, value: String?, note: String, hue: NeoHue,
                pendingIcon: String? = nil, progress: (completed: Int, total: Int)? = nil,
                carried: Bool = false, pendingSpoken: String? = nil) {
        self.title = title
        self.value = value
        self.note = note
        self.hue = hue
        self.pendingIcon = pendingIcon
        self.progress = progress
        self.carried = carried
        self.pendingSpoken = pendingSpoken
    }

    public var body: some View {
        if let pendingSpoken {
            tile.accessibilityValue(pendingSpoken)
        } else {
            tile
        }
    }

    private var tile: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(NeoStyle.name)
            if value == nil, let pendingIcon {
                // Measure with the score font so a first score does not resize the value slot.
                Text("0").font(NeoStyle.blockNumber).hidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .leading) {
                        HStack(spacing: 3) {
                            Image(systemName: pendingIcon)
                            if let progress {
                                ForEach(0..<progress.total, id: \.self) { night in
                                    Capsule().frame(maxWidth: 8, maxHeight: 4)
                                        .opacity(night < progress.completed ? 1 : 0.3)
                                }
                            }
                        }
                    }
                    .accessibilityHidden(true)
            } else {
                Text(value ?? "–").font(NeoStyle.blockNumber).monospacedDigit()
                    .opacity(carried ? 0.8 : 1)
            }
            Text(note).font(NeoStyle.label)
                .lineLimit(pendingIcon == nil ? 1 : 2, reservesSpace: pendingIcon != nil)
        }
        .foregroundStyle(Color.white)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(hue.solid, in: RoundedRectangle(cornerRadius: NeoStyle.readingRadius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: NeoStyle.readingRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// An icon on a round, solid spot, leading a row.
public struct NeoSpot: View {
    let symbol: String
    let hue: NeoHue
    let size: CGFloat

    public init(_ symbol: String, hue: NeoHue, size: CGFloat = 46) {
        self.symbol = symbol
        self.hue = hue
        self.size = size
    }

    public var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(Color.white)
            .frame(width: size, height: size)
            .background(hue.solid, in: Circle())
            .accessibilityHidden(true)
    }
}

/// Colour dots with their names.
public struct NeoKey: View {
    public struct Item: Identifiable {
        public let id: String
        let color: Color
        public init(_ name: String, _ color: Color) { id = name; self.color = color }
    }

    let items: [Item]
    let text: Color

    public init(_ items: [Item], text: Color = StrandPalette.textPrimary) {
        self.items = items
        self.text = text
    }

    public var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: MovaMetrics.space2, alignment: .leading)],
                  alignment: .leading, spacing: 6) {
            ForEach(items) { item in
                HStack(spacing: 6) {
                    Circle().fill(item.color).frame(width: 11, height: 11)
                    Text(item.id).font(NeoStyle.label).foregroundStyle(text)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: - Graphs

/// The arithmetic the graphs share, kept apart so it can be tested without drawing anything.
public enum NeoGraph {
    /// Where `value` sits between `range`'s ends, held to 0...1. A flat range sits in the middle.
    public static func fraction(_ value: Double, in range: ClosedRange<Double>) -> Double {
        guard value.isFinite else { return 0 }
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0.5 }
        return min(1, max(0, (value - range.lowerBound) / span))
    }

    /// A scale for bars: starts low enough that the smallest bar is still a bar, unless zero means zero.
    public static func scale(_ values: [Double], fromZero: Bool = false) -> ClosedRange<Double> {
        let v = values.filter(\.isFinite)
        guard let low = v.min(), let high = v.max() else { return 0...1 }
        if fromZero { return min(0, low)...max(high, min(0, low) + 0.0001) }
        let span = max(high - low, abs(high) * 0.06, 0.0001)
        return (low - span * 0.9)...high
    }

    /// At most `limit` values, each the average of its own run, in order. Gaps stay gaps.
    public static func thin(_ values: [Double?], to limit: Int) -> [Double?] {
        guard limit > 0, values.count > limit else { return values }
        return (0..<limit).map { i in
            let part = values[(i * values.count / limit)..<((i + 1) * values.count / limit)].compactMap { $0 }
            return part.isEmpty ? nil : part.reduce(0, +) / Double(part.count)
        }
    }
}

public struct NeoBar: Equatable, Sendable {
    public let label: String
    public let value: Double?
    /// Spoken, and shown when the bar is touched: the full date rather than the axis letter.
    public let detail: String

    public init(_ label: String, _ value: Double?, detail: String? = nil) {
        self.label = label
        self.value = value
        self.detail = detail ?? label
    }
}

/// Thick rounded bars. The newest is solid; the rest are lighter. `topper` stands on the newest bar.
/// Tap or slide sideways to read any bar.
public struct NeoPillars<Topper: View>: View {
    let bars: [NeoBar]
    let hue: NeoHue
    let height: CGFloat
    let range: ClosedRange<Double>
    let topperSize: CGSize
    let colorFor: ((Double) -> Color)?
    let format: (Double) -> String
    let topper: Topper
    @State private var picked: Int?

    /// - Parameter colorFor: overrides the bar colour by value, for a score with bands.
    public init(_ bars: [NeoBar], hue: NeoHue, height: CGFloat = 150, range: ClosedRange<Double>? = nil,
                topperSize: CGSize = .zero, colorFor: ((Double) -> Color)? = nil,
                format: @escaping (Double) -> String = { "\(Int($0.rounded()))" },
                @ViewBuilder topper: () -> Topper) {
        self.bars = bars
        self.hue = hue
        self.height = height
        self.range = range ?? NeoGraph.scale(bars.compactMap(\.value))
        self.topperSize = topperSize
        self.colorFor = colorFor
        self.format = format
        self.topper = topper()
    }

    private static var axis: CGFloat { 22 }
    private var newest: Int? { bars.lastIndex { $0.value != nil } }

    private func geometry(_ width: CGFloat) -> (step: CGFloat, bar: CGFloat) {
        let n = CGFloat(max(1, bars.count))
        let gap: CGFloat = bars.count <= 8 ? 8 : bars.count <= 16 ? 5 : bars.count <= 40 ? 3 : 1.5
        // A handful of bars must not stretch into slabs.
        let bar = min(58, max(1.5, (width - gap * (n - 1)) / n))
        let step = bars.count > 1 ? (width - bar) / (n - 1) : 0
        return (step, bar)
    }

    private func top(_ value: Double, bar: CGFloat) -> CGFloat {
        let base = height - Self.axis
        let room = max(10, base - max(topperSize.height, picked == nil ? 4 : 26))
        return base - max(min(bar, 26), NeoGraph.fraction(value, in: range) * room)
    }

    public var body: some View {
        GeometryReader { geo in
            let g = geometry(geo.size.width)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in draw(&ctx, size, g) }
                if let newest, let value = bars[newest].value, topperSize != .zero, picked == nil {
                    let x = CGFloat(newest) * g.step + g.bar / 2
                    topper.frame(width: topperSize.width, height: topperSize.height)
                        .offset(x: min(geo.size.width - topperSize.width + 12, max(-12, x - topperSize.width / 2)),
                                y: top(value, bar: g.bar) - topperSize.height + 3)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { point in pick(point.x, g, toggles: true) }
            .simultaneousGesture(DragGesture(minimumDistance: 14).onChanged { d in
                if abs(d.translation.width) > abs(d.translation.height) { pick(d.location.x, g, toggles: false) }
            }.onEnded { _ in picked = nil })
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(Text(spoken))
        .onChange(of: bars) { _ in picked = nil }
    }

    private var spoken: String {
        let known = bars.filter { $0.value != nil }
        guard known.count <= 14 else {
            let v = known.compactMap(\.value)
            return "\(known.first?.detail ?? "") – \(known.last?.detail ?? ""): \(format(v.min() ?? 0)) – \(format(v.max() ?? 0))"
        }
        return known.map { "\($0.detail): \(format($0.value ?? 0))" }.joined(separator: ", ")
    }

    private func pick(_ x: CGFloat, _ g: (step: CGFloat, bar: CGFloat), toggles: Bool) {
        guard !bars.isEmpty else { return }
        let i = g.step > 0 ? Int(((x - g.bar / 2) / g.step).rounded()) : 0
        let next = min(bars.count - 1, max(0, i))
        guard bars[next].value != nil else { return }
        picked = toggles && picked == next ? nil : next
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ g: (step: CGFloat, bar: CGFloat)) {
        let base = height - Self.axis, solid = picked ?? newest
        for (i, item) in bars.enumerated() {
            let x = CGFloat(i) * g.step, middle = x + g.bar / 2
            if let value = item.value {
                let y = top(value, bar: g.bar)
                let rect = CGRect(x: x, y: y, width: g.bar, height: base - y)
                let own = colorFor?(value)
                let fill = i == solid ? (own ?? hue.strong) : (own?.opacity(0.5) ?? hue.mid)
                ctx.fill(Path(roundedRect: rect, cornerRadius: min(g.bar / 2, 16), style: .continuous), with: .color(fill))
                if g.bar >= 26, rect.height >= 24 {
                    let words = Text(format(value)).font(.system(size: 13, weight: .heavy)).monospacedDigit()
                        .foregroundColor(i == solid ? NeoStyle.trackOnHue : StrandPalette.textPrimary)
                    let shown = ctx.resolve(words), wide = shown.measure(in: size).width
                    if wide <= g.bar - 4 { ctx.draw(shown, at: CGPoint(x: middle, y: y + 14)) }
                }
            } else if g.bar >= 4 {
                ctx.fill(Path(ellipseIn: CGRect(x: middle - 3, y: base - 7, width: 6, height: 6)),
                         with: .color(hue.mid.opacity(0.6)))
            }
            if !item.label.isEmpty {
                let strong = i == solid
                let words = ctx.resolve(Text(item.label).font(.system(size: 12, weight: strong ? .heavy : .semibold))
                    .foregroundColor(strong ? StrandPalette.textPrimary : StrandPalette.textSecondary))
                let half = words.measure(in: size).width / 2
                ctx.draw(words, at: CGPoint(x: min(size.width - half, max(half, middle)), y: height - 8))
            }
        }
        if let picked, let value = bars[picked].value {
            let words = ctx.resolve(Text("\(bars[picked].detail)  \(format(value))").font(.system(size: 13, weight: .bold))
                .foregroundColor(StrandPalette.surfaceRaised))
            let w = words.measure(in: size).width + 20, middle = CGFloat(picked) * g.step + g.bar / 2
            let left = min(size.width - w, max(0, middle - w / 2))
            ctx.fill(Path(roundedRect: CGRect(x: left, y: 0, width: w, height: 24), cornerRadius: 12),
                     with: .color(StrandPalette.textPrimary))
            ctx.draw(words, at: CGPoint(x: left + w / 2, y: 12))
        }
    }
}

public extension NeoPillars where Topper == EmptyView {
    init(_ bars: [NeoBar], hue: NeoHue, height: CGFloat = 150, range: ClosedRange<Double>? = nil,
         colorFor: ((Double) -> Color)? = nil,
         format: @escaping (Double) -> String = { "\(Int($0.rounded()))" }) {
        self.init(bars, hue: hue, height: height, range: range, colorFor: colorFor, format: format) { EmptyView() }
    }
}

/// A day as low-to-high capsules, one per slot. An empty slot stays empty.
public struct NeoCapsules: View {
    public struct Span: Equatable, Sendable {
        public let low: Double
        public let high: Double
        public init(_ low: Double, _ high: Double) { self.low = min(low, high); self.high = max(low, high) }
    }

    let spans: [Span?]
    let hue: NeoHue
    let baseline: Double?
    let axis: [String]
    let height: CGFloat
    let spoken: String

    public init(_ spans: [Span?], hue: NeoHue = .heart, baseline: Double? = nil, axis: [String] = [],
                height: CGFloat = 130, accessibilityLabel: String) {
        self.spans = spans
        self.hue = hue
        self.baseline = baseline
        self.axis = axis
        self.height = height
        self.spoken = accessibilityLabel
    }

    public var body: some View {
        Canvas { ctx, size in
            let known = spans.compactMap { $0 }
            let low = min(known.map(\.low).min() ?? 0, baseline ?? .infinity)
            let high = max(known.map(\.high).max() ?? 1, baseline ?? -.infinity)
            let range = low...max(high, low + 1)
            let foot: CGFloat = axis.isEmpty ? 4 : 24, room = size.height - foot - 6
            func y(_ v: Double) -> CGFloat { 6 + room * (1 - NeoGraph.fraction(v, in: range)) }
            if let baseline {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y(baseline)))
                line.addLine(to: CGPoint(x: size.width, y: y(baseline)))
                ctx.stroke(line, with: .color(hue.strong.opacity(0.55)),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 7]))
            }
            let step = size.width / CGFloat(max(1, spans.count)), bar = max(2, min(16, step - 3))
            let last = spans.lastIndex { $0 != nil }
            for (i, span) in spans.enumerated() {
                guard let span else { continue }
                let y0 = y(span.high), tall = max(bar, y(span.low) - y0)
                let rect = CGRect(x: CGFloat(i) * step + (step - bar) / 2, y: min(y0, size.height - foot - tall),
                                  width: bar, height: tall)
                let busy = NeoGraph.fraction(span.high, in: range) > 0.66
                ctx.fill(Path(roundedRect: rect, cornerRadius: bar / 2),
                         with: .color(i == last || busy ? hue.strong : hue.strong.opacity(0.6)))
            }
            for (i, word) in axis.enumerated() {
                let text = ctx.resolve(Text(word).font(.system(size: 12, weight: .semibold))
                    .foregroundColor(StrandPalette.textSecondary))
                let half = text.measure(in: size).width / 2
                let x = size.width * CGFloat(i) / CGFloat(max(1, axis.count - 1))
                ctx.draw(text, at: CGPoint(x: min(size.width - half, max(half, x)), y: size.height - 8))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(Text(spoken))
    }
}

/// A night as hills on a dark block: the deeper the sleep, the taller the hill.
public struct NeoHills: View {
    public enum Stage: Sendable, CaseIterable {
        case awake, rem, light, deep

        public var color: Color {
            switch self {
            case .awake: return Color(hex: "#FFC46B")
            case .rem:   return Color(hex: "#7CC0F5")
            case .light: return Color(hex: "#9385EC")
            case .deep:  return Color(hex: "#5B49C9")
            }
        }

        var share: CGFloat {
            switch self {
            case .awake: return 0.2
            case .rem:   return 0.46
            case .light: return 0.7
            case .deep:  return 1
            }
        }
    }

    public struct Run: Equatable, Sendable {
        public let stage: Stage
        public let minutes: Double
        public init(_ stage: Stage, minutes: Double) { self.stage = stage; self.minutes = minutes }
    }

    let runs: [Run]
    let axis: [String]
    let height: CGFloat
    let spoken: String

    public init(_ runs: [Run], axis: [String], height: CGFloat = 170, accessibilityLabel: String) {
        self.runs = runs
        self.axis = axis
        self.height = height
        self.spoken = accessibilityLabel
    }

    public var body: some View {
        Canvas { ctx, size in
            let total = max(1, runs.map(\.minutes).reduce(0, +)), base = size.height - 24
            var x: CGFloat = 0
            for run in runs {
                let w = size.width * run.minutes / total, h = base * run.stage.share, r = min(w / 2, 14)
                var hill = Path()
                hill.move(to: CGPoint(x: x, y: base))
                hill.addLine(to: CGPoint(x: x, y: base - h + r))
                hill.addQuadCurve(to: CGPoint(x: x + r, y: base - h), control: CGPoint(x: x, y: base - h))
                hill.addLine(to: CGPoint(x: x + w - r, y: base - h))
                hill.addQuadCurve(to: CGPoint(x: x + w, y: base - h + r), control: CGPoint(x: x + w, y: base - h))
                hill.addLine(to: CGPoint(x: x + w, y: base))
                hill.closeSubpath()
                ctx.fill(hill, with: .color(run.stage.color))
                x += w
            }
            for (i, word) in axis.enumerated() {
                let text = ctx.resolve(Text(word).font(.system(size: 12, weight: .semibold))
                    .foregroundColor(NeoStyle.onNightSoft))
                let half = text.measure(in: size).width / 2
                let at = size.width * CGFloat(i) / CGFloat(max(1, axis.count - 1))
                ctx.draw(text, at: CGPoint(x: min(size.width - half, max(half, at)), y: size.height - 8))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(Text(spoken))
    }
}

/// Where a reading sits against its usual range. Positions are 0...1 along the track.
public struct NeoUsualSlider: View {
    let position: Double
    let usual: ClosedRange<Double>
    let hue: NeoHue

    /// Places `value` and its `usual` range on a track with a little room either side of both.
    public init(value: Double, usual range: ClosedRange<Double>, hue: NeoHue) {
        let span = max(range.upperBound - range.lowerBound, 0.0001)
        let low = min(range.lowerBound - span * 0.6, value - span * 0.15)
        let high = max(range.upperBound + span * 0.6, value + span * 0.15)
        position = NeoGraph.fraction(value, in: low...high)
        usual = NeoGraph.fraction(range.lowerBound, in: low...high)...NeoGraph.fraction(range.upperBound, in: low...high)
        self.hue = hue
    }

    public var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(NeoStyle.trackOnHue).frame(height: 6)
                Capsule().fill(hue.mid).frame(width: w * (usual.upperBound - usual.lowerBound), height: 6)
                    .offset(x: w * usual.lowerBound)
                Circle().fill(hue.strong).frame(width: 16, height: 16)
                    .overlay(Circle().strokeBorder(NeoStyle.trackOnHue, lineWidth: 3))
                    .offset(x: min(w - 16, max(0, w * position - 8)))
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 20)
        .accessibilityHidden(true)
    }
}

/// Seven or so small bars for a tile.
public struct NeoMiniBars: View {
    let values: [Double?]
    let hue: NeoHue

    public init(_ values: [Double?], hue: NeoHue) {
        self.values = NeoGraph.thin(values, to: 14)
        self.hue = hue
    }

    public var body: some View {
        Canvas { ctx, size in
            let range = NeoGraph.scale(values.compactMap { $0 }), last = values.lastIndex { $0 != nil }
            let step = size.width / CGFloat(max(1, values.count)), bar = min(18, step * 0.7)
            for (i, value) in values.enumerated() {
                let h = value.map { max(bar, size.height * NeoGraph.fraction($0, in: range)) } ?? 4
                let rect = CGRect(x: CGFloat(i) * step, y: size.height - h, width: bar, height: h)
                ctx.fill(Path(roundedRect: rect, cornerRadius: min(bar, h) / 2),
                         with: .color(i == last ? hue.strong : value == nil ? hue.mid.opacity(0.5) : hue.mid))
            }
        }
        .frame(height: 34)
        .accessibilityHidden(true)
    }
}

/// A fat bar with a tick where it usually ends. Fractions are 0...1.
public struct NeoCompareBar: View {
    let fraction: Double
    let usual: Double?
    let color: Color
    let track: Color
    let height: CGFloat

    public init(_ fraction: Double, usual: Double? = nil, color: Color, track: Color = NeoStyle.track,
                height: CGFloat = 22) {
        self.fraction = min(1, max(0, fraction))
        self.usual = usual.map { min(1, max(0, $0)) }
        self.color = color
        self.track = track
        self.height = height
    }

    public var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                if fraction > 0 { Capsule().fill(color).frame(width: max(height, geo.size.width * fraction)) }
                if let usual {
                    Capsule().fill(StrandPalette.textPrimary).frame(width: 4, height: height + 6)
                        .offset(x: min(geo.size.width - 4, geo.size.width * usual))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A year of days, one dot each, a row per month.
public struct NeoYearDots: View {
    let months: [(name: String, days: [Color?])]
    let spoken: String

    /// `nil` in `days` draws the "no data" dot; leave days that have not happened off the end.
    public init(months: [(name: String, days: [Color?])], accessibilityLabel: String) {
        self.months = months
        self.spoken = accessibilityLabel
    }

    public var body: some View {
        Canvas { ctx, size in
            let left: CGFloat = 20, step = (size.width - left) / 31, row = size.height / CGFloat(max(1, months.count))
            let dot = min(step, row) - 1.8
            for (r, month) in months.enumerated() {
                let y = (CGFloat(r) + 0.5) * row
                ctx.draw(Text(month.name).font(.system(size: 11, weight: .bold)).foregroundColor(StrandPalette.textSecondary),
                         at: CGPoint(x: 6, y: y))
                for (d, color) in month.days.enumerated() {
                    let box = CGRect(x: left + CGFloat(d) * step + (step - dot) / 2, y: y - dot / 2, width: dot, height: dot)
                    ctx.fill(Path(ellipseIn: box), with: .color(color ?? NeoStyle.track))
                }
            }
        }
        .frame(height: CGFloat(months.count) * 15)
        .accessibilityElement()
        .accessibilityLabel(Text(spoken))
    }
}
