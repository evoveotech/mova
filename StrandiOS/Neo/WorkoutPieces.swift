import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - Workout pages: shared pieces

/// The five heart rate zones as named on the iPhone workout pages.
enum WorkoutZone {
    static func name(_ zone: Int) -> String {
        switch zone {
        case 1: return String(localized: "Easy")
        case 2: return String(localized: "Fat burn")
        case 3: return String(localized: "Cardio")
        case 4: return String(localized: "Hard")
        case 5: return String(localized: "Peak")
        default: return String(localized: "Below Zone 1")
        }
    }

    /// Light to deep, all from the one heart hue.
    static func color(_ zone: Int) -> Color {
        switch zone {
        case 1: return NeoHue.heart.mid.opacity(0.75)
        case 2: return NeoHue.heart.mid
        case 3: return NeoHue.heart.strong.opacity(0.75)
        case 4: return NeoHue.heart.strong
        default: return NeoHue.heart.solid
        }
    }
}

/// One fat bar per zone on the pale heart block. Bars are drawn against the busiest zone.
struct WorkoutZoneBars: View {
    struct Row: Equatable {
        let zone: Int
        let amount: Double
        let value: String
        var detail: String?
    }

    let rows: [Row]
    var note: String?
    @ScaledMetric(relativeTo: .subheadline) private var nameWidth: CGFloat = 74

    var body: some View {
        let most = max(rows.map(\.amount).max() ?? 0, 0.0001)
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            ForEach(rows, id: \.zone) { row in
                HStack(spacing: MovaMetrics.rowSpacing) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(WorkoutZone.name(row.zone))
                        if let detail = row.detail {
                            Text(detail).font(NeoStyle.note).foregroundStyle(StrandPalette.textSecondary)
                        }
                    }
                    .frame(width: min(nameWidth, 130), alignment: .leading)
                    NeoCompareBar(row.amount / most, color: WorkoutZone.color(row.zone),
                                    track: NeoStyle.trackOnHue, height: 20)
                    Text(row.value).monospacedDigit().frame(minWidth: 40, alignment: .trailing)
                }
                .font(NeoStyle.name)
                .foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Zone \(row.zone), \(WorkoutZone.name(row.zone)): \([row.value, row.detail].compactMap { $0 }.joined(separator: ", "))"))
            }
            if let note {
                Text(note).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .neoBlock(.heart)
    }
}

enum WorkoutLook {
    /// A sport keeps one colour wherever it shows up.
    static func hue(_ sport: String) -> NeoHue {
        let name = sport.lowercased()
        func has(_ words: String...) -> Bool { words.contains { name.contains($0) } }
        if has("run", "walk", "hik", "ruck", "stair", "tread") { return .effort }
        if has("strength", "weight", "lift", "bodybuild", "functional", "hiit", "cross", "calisthen") { return .rest }
        if has("cycl", "bik", "ride", "spin") { return .oxygen }
        if has("swim", "row", "surf", "paddle board", "kayak", "sail", "ski", "snow", "skat") { return .charge }
        if has("yoga", "pilates", "stretch", "meditat", "breath", "danc", "ballet") { return .breath }
        if has("box", "martial", "judo", "jitsu", "muay", "wrestl", "karate") { return .heart }
        return .warm
    }
}

/// The big buttons under a workout page's main block.
struct WorkoutButtonStyle: ButtonStyle {
    /// `light` is the white button on the page, `onTrack` the grey one inside a white block.
    enum Kind { case dark, light, heart, onTrack }
    var kind: Kind = .dark
    @Environment(\.isEnabled) private var isEnabled

    private var fill: Color {
        switch kind {
        case .dark:  return StrandPalette.textPrimary
        case .light: return NeoHue.plain.pale
        case .heart: return NeoHue.heart.solid
        case .onTrack: return NeoStyle.track
        }
    }

    private var words: Color {
        switch kind {
        case .dark:          return StrandPalette.surfaceBase
        case .light, .onTrack: return StrandPalette.textPrimary
        case .heart:         return .white
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NeoStyle.cardTitle)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.75)
            .foregroundStyle(words)
            .padding(.horizontal, MovaMetrics.space3)
            .padding(.vertical, MovaMetrics.space2)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(fill, in: RoundedRectangle(cornerRadius: 27, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
            .opacity(!isEnabled ? StrandPalette.disabledOpacity : configuration.isPressed ? 0.75 : 1)
    }
}
