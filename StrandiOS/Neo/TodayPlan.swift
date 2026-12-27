import SwiftUI
import StrandDesign

// MARK: - What the iPhone Today shows, and in what order

/// The wearer's saved layout, with one difference from the Mac: someone who has never changed it gets the
/// page as designed, where each reading appears once. A saved choice is always followed exactly.
struct TodayPlan {
    let sections: [TodaySection]
    let metrics: [KeyMetric]
    let cards: [DashboardCard]
    /// True until the wearer moves a section.
    let standardOrder: Bool

    private static let order: [TodaySection] = [
        .hero, .liveSession, .heartRate, .recoveryVitals, .keyMetrics, .workouts, .yourCards,
        .synthesis, .menstrualCycle, .journal, .addedCards,
    ]

    init(orderRaw: String, hiddenRaw: String, metricsRaw: String, cardsRaw: String, hydration: Bool, coach: Bool) {
        sections = TodayLayoutPrefs.visibleOrder(orderRaw: Self.orderRaw(orderRaw), hiddenRaw: hiddenRaw)
        metrics = KeyMetricPrefs.decodeEnabled(Self.metricsRaw(metricsRaw, hiddenRaw: hiddenRaw))
        cards = DashboardCardPrefs.decodeEnabled(Self.cardsRaw(cardsRaw, hiddenRaw: hiddenRaw))
            .filter { hydration || $0 != .hydration }
            .filter { coach || $0 != .coach }
        let saved = TodayLayoutPrefs.decodeOrder(orderRaw)
        standardOrder = saved == TodaySection.defaultOrder || saved == Self.order
    }

    // MARK: Untouched layouts
    //
    // The customise sheet reads these too, so it lists what the page really shows.

    static func orderRaw(_ raw: String) -> String {
        TodayLayoutPrefs.decodeOrder(raw) == TodaySection.defaultOrder ? TodayLayoutPrefs.encode(order) : raw
    }

    /// Readings already drawn by a section above are left out, unless that section is hidden.
    static func metricsRaw(_ raw: String, hiddenRaw: String) -> String {
        guard KeyMetricPrefs.decodeEnabled(raw) == KeyMetric.defaultOrder else { return raw }
        let hidden = Set(TodayLayoutPrefs.decodeHidden(hiddenRaw))
        let scores: [KeyMetric] = hidden.contains(.hero) ? [.charge, .effort, .rest] : []
        let vitals: [KeyMetric] = hidden.contains(.recoveryVitals) ? [.hrv, .restingHr, .bloodOxygen, .respiratory] : []
        return KeyMetricPrefs.encode(scores + vitals + [.steps, .calories, .weight])
    }

    static func cardsRaw(_ raw: String, hiddenRaw: String) -> String {
        guard DashboardCardPrefs.decodeEnabled(raw) == DashboardCard.defaultSelection else { return raw }
        let hidden = Set(TodayLayoutPrefs.decodeHidden(hiddenRaw))
        var cards: [DashboardCard] = [.fitnessAge, .vitality, .vo2max, .sleep]
        if hidden.contains(.recoveryVitals) {
            cards.append(.stress)
            if hidden.contains(.keyMetrics) { cards += [.hrv, .restingHr] }
        }
        return DashboardCardPrefs.encode(cards)
    }

    // MARK: Shape

    func follows(_ first: TodaySection, _ second: TodaySection) -> Bool {
        guard let i = sections.firstIndex(of: second), i > 0 else { return false }
        return sections[i - 1] == first
    }

    /// Steps, calories and weight make a page section called Activity; any other mix is "Key metrics".
    var metricsAreActivity: Bool { Set(metrics).isSubset(of: [.steps, .calories, .weight]) }

    /// Slow-moving numbers sit in small tiles under "Long term"; any other mix gets full tiles.
    var cardsAreLongTerm: Bool {
        !cards.isEmpty && Set(cards).isSubset(of: [.fitnessAge, .vitality, .vo2max, .sleep])
    }

    /// Weight changes slowly, so it joins the long-term tiles when both sections are in their plain form.
    private var weightIsLongTerm: Bool {
        cardsAreLongTerm && sections.contains(.yourCards) && Set(metrics) == [.steps, .calories, .weight]
    }

    var metricKinds: [TodayReading.Kind] {
        metrics.filter { $0 != .weight || !weightIsLongTerm }.map(TodayReading.Kind.init)
    }

    var longTermKinds: [TodayReading.Kind] {
        var kinds = cards.compactMap(TodayReading.Kind.init)
        if weightIsLongTerm { kinds.insert(.weight, at: kinds.last == .sleep ? kinds.count - 1 : kinds.count) }
        return kinds
    }

    /// Whether another visible section already carries this reading.
    func showsElsewhere(_ kind: TodayReading.Kind) -> Bool {
        (sections.contains(.keyMetrics) && metricKinds.contains(kind))
            || (sections.contains(.yourCards) && cards.compactMap(TodayReading.Kind.init).contains(kind))
    }

    enum CardGroup {
        case tiles([TodayReading.Kind])
        case row(DashboardCard)
    }

    /// The chosen cards in order, with neighbouring readings gathered into one grid.
    var cardGroups: [CardGroup] {
        var groups: [CardGroup] = []
        for card in cards {
            guard let kind = TodayReading.Kind(card) else { groups.append(.row(card)); continue }
            if case .tiles(let kinds)? = groups.last {
                groups[groups.count - 1] = .tiles(kinds + [kind])
            } else {
                groups.append(.tiles([kind]))
            }
        }
        return groups
    }
}

// MARK: - One reading

/// A reading ready to draw. `LiquidTodayView` fills it in, so every place that shows it shows the same thing.
struct TodayReading: Identifiable {
    enum Kind: String {
        case charge, effort, rest, restingHr, hrv, oxygen, breathing, skin, stress
        case steps, calories, weight, fitnessAge, vitality, vo2max, sleep, hydration, netEnergy

        init(_ metric: KeyMetric) {
            switch metric {
            case .charge: self = .charge
            case .effort: self = .effort
            case .rest: self = .rest
            case .hrv: self = .hrv
            case .restingHr: self = .restingHr
            case .bloodOxygen: self = .oxygen
            case .respiratory: self = .breathing
            case .steps: self = .steps
            case .weight: self = .weight
            case .calories: self = .calories
            case .skinTemp: self = .skin
            case .netEnergy: self = .netEnergy
            }
        }

        /// nil for the cards that are a way in to something rather than a reading.
        init?(_ card: DashboardCard) {
            switch card {
            case .hrv: self = .hrv
            case .restingHr: self = .restingHr
            case .respiratory: self = .breathing
            case .steps: self = .steps
            case .stress: self = .stress
            case .fitnessAge: self = .fitnessAge
            case .vo2max: self = .vo2max
            case .vitality: self = .vitality
            case .bloodOxygen: self = .oxygen
            case .skinTemp: self = .skin
            case .sleep: self = .sleep
            case .calories: self = .calories
            case .hydration: self = .hydration
            case .stepsAverage30, .coupled, .coach: return nil
            }
        }

        var title: LocalizedStringKey {
            switch self {
            case .charge: return "Charge"
            case .effort: return "Effort"
            case .rest: return "Rest"
            case .restingHr: return "Resting HR"
            case .hrv: return "HRV"
            case .oxygen: return "Blood oxygen"
            case .breathing: return "Breathing"
            case .skin: return "Skin temperature"
            case .stress: return "Stress"
            case .steps: return "Steps"
            case .calories: return "Calories"
            case .weight: return "Weight"
            case .fitnessAge: return "Fitness age"
            case .vitality: return "Vitality"
            case .vo2max: return "VO₂ max"
            case .sleep: return "Sleep"
            case .hydration: return "Hydration"
            case .netEnergy: return "Net energy"
            }
        }

        var hue: NeoHue {
            switch self {
            case .charge, .hrv, .fitnessAge: return .charge
            case .effort, .steps, .calories, .netEnergy: return .effort
            case .rest, .stress, .sleep: return .rest
            case .restingHr: return .heart
            case .oxygen, .vo2max, .hydration: return .oxygen
            case .breathing, .vitality: return .breath
            case .skin, .weight: return .warm
            }
        }
    }

    enum Art {
        case none
        case usual(Double, ClosedRange<Double>)
        case bars([Double?])
        /// Stress on its own 0 to 3 scale.
        case calm(Double)
        case goal(Double)
    }

    let kind: Kind
    var title: LocalizedStringKey?
    let value: String?
    var unit: String?
    let note: String
    var art: Art = .none
    let route: TabRoute

    var id: Kind { kind }
}

// MARK: - Tiles

struct TodayTile: View {
    let reading: TodayReading

    var body: some View {
        let hue = reading.kind.hue
        NavigationLink(value: reading.route) {
            NeoReadingTile(reading.title ?? reading.kind.title, value: reading.value, unit: reading.unit,
                             note: reading.note, hue: hue) {
                switch reading.art {
                case .none: EmptyView()
                case .usual(let value, let range): NeoUsualSlider(value: value, usual: range, hue: hue)
                case .bars(let values): NeoMiniBars(values, hue: hue)
                case .calm(let score): TodayCalmScale(score: score, hue: hue)
                case .goal(let fraction):
                    NeoCompareBar(fraction, color: hue.strong, track: NeoStyle.trackOnHue, height: 12)
                }
            }
        }
        .buttonStyle(LiquidPressStyle())
    }
}

/// Where a stress score sits from 0 to 3, with the calm third filled in.
private struct TodayCalmScale: View {
    let score: Double
    let hue: NeoHue

    var body: some View {
        GeometryReader { geo in
            let at = geo.size.width * NeoGraph.fraction(score, in: 0...3)
            ZStack(alignment: .leading) {
                Capsule().fill(NeoStyle.trackOnHue).frame(height: 6)
                Capsule().fill(hue.mid).frame(width: geo.size.width / 3, height: 6)
                Circle().fill(hue.strong).frame(width: 16, height: 16)
                    .overlay(Circle().strokeBorder(NeoStyle.trackOnHue, lineWidth: 3))
                    .offset(x: min(geo.size.width - 16, max(0, at - 8)))
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 20)
        .accessibilityHidden(true)
    }
}

/// Rows of tiles, each row as tall as its tallest. One to a row at the largest text sizes.
/// `columns` is the floor — the grid adds columns when the pane has room for them (iPad windows,
/// an iOS build on a Mac), so tiles don't sit as a two-up strip down a wide window.
struct TodayGrid<Tile: View>: View {
    let readings: [TodayReading]
    let columns: Int
    let tile: (TodayReading) -> Tile
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The grid's own width, measured without a GeometryReader (which would greedily take the
    /// lazy stack's unbounded height). Zero on the first frame → the requested `columns` apply.
    @State private var fitWidth: CGFloat = 0

    init(_ readings: [TodayReading], columns: Int = 2, @ViewBuilder tile: @escaping (TodayReading) -> Tile) {
        self.readings = readings
        self.columns = columns
        self.tile = tile
    }

    private struct Row: Identifiable {
        let id: Int
        let readings: [TodayReading]
    }

    private var fittedColumns: Int {
        guard fitWidth > 0 else { return columns }
        return min(4, max(columns, Int((fitWidth + 10) / 220)))
    }

    private var rows: [Row] {
        let most = typeSize.isAccessibilitySize ? 1 : fittedColumns
        var left = readings[...]
        var rows: [Row] = []
        while !left.isEmpty {
            // A single tile alone on the last row reads worse than two balanced rows.
            let take = most >= 3 && left.count == most + 1 ? most - 1 : most
            rows.append(Row(id: rows.count, readings: Array(left.prefix(take))))
            left = left.dropFirst(take)
        }
        return rows
    }

    var body: some View {
        VStack(spacing: 10) {
            ForEach(rows) { row in
                HStack(spacing: 10) {
                    ForEach(row.readings) { tile($0) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { fitWidth = $0 }
    }
}

extension TodayGrid where Tile == TodayTile {
    init(_ readings: [TodayReading]) {
        self.init(readings) { TodayTile(reading: $0) }
    }
}

struct TodayFact: View {
    let reading: TodayReading

    var body: some View {
        NavigationLink(value: reading.route) {
            NeoFact(reading.title ?? reading.kind.title, value: reading.value, unit: reading.unit)
        }
        .buttonStyle(LiquidPressStyle())
    }
}

/// The word at the right of a section title. Its touch area is full size without making the title taller.
struct TodayEditButton: View {
    let label: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Edit").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                .frame(minWidth: NeoStyle.minHitTarget, minHeight: NeoStyle.minHitTarget, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -MovaMetrics.space3)
        .accessibilityLabel(label)
    }
}

/// A quiet way on to a fuller list.
struct TodayLink: View {
    let title: LocalizedStringKey
    let route: TabRoute

    var body: some View {
        NavigationLink(value: route) {
            HStack(spacing: MovaMetrics.space2) {
                Text(title).font(NeoStyle.name).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(NeoStyle.label)
                    .foregroundStyle(StrandPalette.textSecondary).accessibilityHidden(true)
            }
            .foregroundStyle(StrandPalette.textPrimary)
            .neoBlock(.plain, radius: NeoStyle.factRadius, padding: 14)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(LiquidPressStyle())
    }
}
