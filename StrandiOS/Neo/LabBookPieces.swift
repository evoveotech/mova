import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandImport
import WhoopStore

// MARK: - MOVA Lab Book: shared pieces
//
// Colours here only tell the categories apart. Nothing in the Lab Book may colour or word a value as good
// or bad.

enum LabBookLook {
    static func hue(_ category: LabMarkerCategory) -> NeoHue {
        switch category {
        case .bloodPanel:      return .heart
        case .bloodPressure:   return .oxygen
        case .bodyMeasurement: return .warm
        default:               return .plain
        }
    }

    /// "4 Dec" for a stored day, without the year.
    static func shortDay(_ day: String) -> String {
        LabBookFormat.dayFromKey(day).split(separator: " ").prefix(2).joined(separator: " ")
    }

    /// The older copy joins its parts with middle dots and arrows.
    static func plain(_ text: String) -> String {
        healthText(text).replacingOccurrences(of: " · ", with: ", ").replacingOccurrences(of: " → ", with: ", ")
    }
}

/// The two counts at the top of the book.
struct LabBookCount: View {
    let count: Int
    let words: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(count)").font(.system(size: 72, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.4)
            Text(words).font(NeoStyle.name).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(StrandPalette.textPrimary)
        .accessibilityElement(children: .combine)
    }
}

/// One marker in its category's block.
struct LabBookRow: View {
    let name: String
    let when: String
    let values: [Double]
    /// nil when the latest entry is words rather than a number.
    let value: String?
    let unit: String
    let words: String?
    let hue: NeoHue
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                Text(when).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                if value == nil, let words {
                    Text(words).font(NeoStyle.body).foregroundStyle(StrandPalette.textPrimary)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if values.count > 1, !textSize.isAccessibilitySize {
                let shown = values.suffix(6)
                NeoMiniBars(shown.map { Optional($0) }, hue: hue == .plain ? .charge : hue)
                    .frame(width: CGFloat(shown.count) * 11)
            }
            if value != nil {
                VStack(alignment: .trailing, spacing: 0) {
                    NeoNumber(value, font: NeoStyle.tileNumber)
                    Text(unit).font(NeoStyle.unit).foregroundStyle(StrandPalette.textPrimary)
                }
            }
            Image(systemName: "chevron.right").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 54)
        .contentShape(Rectangle())
    }
}

/// A few choices on a grey track, for use inside a white block.
struct LabBookPills<Value: Hashable>: View {
    let label: LocalizedStringKey
    let options: [(Value, String)]
    @Binding var selection: Value
    var track: Color = NeoStyle.track

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, name in
                let on = value == selection
                Button { selection = value } label: {
                    Text(name).font(NeoStyle.button).lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(on ? StrandPalette.surfaceRaised : StrandPalette.textSecondary)
                        .padding(.horizontal, MovaMetrics.space2)
                        .frame(maxWidth: .infinity, minHeight: NeoStyle.minHitTarget)
                        .background(on ? StrandPalette.textPrimary : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(MovaMetrics.space1)
        .background(track, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// Each reading beside the signal's average over the days before it. The two sides keep their own scales.
struct LabBookPairs: View {
    let pairs: [WindowedPair]
    let marker: (Double) -> String
    let signal: (Double) -> String

    private static let tall: CGFloat = 126

    var body: some View {
        let mine = NeoGraph.scale(pairs.map(\.markerValue)), theirs = NeoGraph.scale(pairs.map(\.wearableMean))
        HStack(alignment: .bottom, spacing: MovaMetrics.space3) {
            ForEach(pairs, id: \.day) { pair in
                VStack(spacing: 6) {
                    HStack(alignment: .bottom, spacing: 3) {
                        bar(marker(pair.markerValue), NeoGraph.fraction(pair.markerValue, in: mine),
                            NeoHue.oxygen.solid, .white)
                        bar(signal(pair.wearableMean), NeoGraph.fraction(pair.wearableMean, in: theirs),
                            NeoHue.heart.mid, StrandPalette.textPrimary)
                    }
                    Text(LabBookLook.shortDay(pair.day)).font(NeoStyle.unit)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(LabBookFormat.dayFromKey(pair.day)): \(marker(pair.markerValue)), \(signal(pair.wearableMean))")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func bar(_ text: String, _ share: Double, _ fill: Color, _ ink: Color) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).monospacedDigit()
            .foregroundStyle(ink)
            .lineLimit(1).minimumScaleFactor(0.5)
            .padding(.horizontal, 2)
            .padding(.top, 9)
            .frame(maxWidth: 32)
            .frame(height: max(34, Self.tall * share), alignment: .top)
            .background(fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// A named box to type in.
struct LabBookField<Content: View>: View {
    let title: String
    var fill: Color = StrandPalette.surfaceRaised
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            content()
                .textFieldStyle(.plain)
                .foregroundStyle(StrandPalette.textPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .background(fill, in: RoundedRectangle(cornerRadius: NeoStyle.factRadius, style: .continuous))
        }
    }
}
