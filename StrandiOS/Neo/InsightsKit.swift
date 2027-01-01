import SwiftUI
import StrandDesign

// MARK: - MOVA Insights: the small pieces these pages share
//
// Tags, chips, fat labelled bars and rules, used by What moves you, Insights, Intelligence, Explore,
// Compare, the Day page and the Deep timeline.

/// Blue lifts and orange lowers, everywhere on these pages.
enum InsightsTone {
    static func hue(good: Bool?) -> NeoHue {
        guard let good else { return .plain }
        return good ? .charge : .effort
    }

    /// The mark for a direction. Grey when nothing moved.
    static func mark(good: Bool?) -> Color { good == nil ? NeoHue.plain.mid : hue(good: good).strong }

    /// A minus sign that lines up with the plus.
    static func signed(_ value: Int) -> String { value > 0 ? "+\(value)" : value < 0 ? "\u{2212}\(-value)" : "0" }
}

/// A short label on a pill.
struct InsightsTag: View {
    enum Look { case dark, grey, white }
    let text: String
    var look: Look = .grey

    init(_ text: String, _ look: Look = .grey) {
        self.text = text
        self.look = look
    }

    var body: some View {
        Text(text).font(NeoStyle.unit)
            .foregroundStyle(look == .dark ? StrandPalette.surfaceRaised : StrandPalette.textPrimary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, MovaMetrics.space3).padding(.vertical, 6)
            .background(fill, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }

    private var fill: Color {
        switch look {
        case .dark:  return StrandPalette.textPrimary
        case .grey:  return NeoStyle.track
        case .white: return NeoStyle.trackOnHue
        }
    }
}

/// Running text that wraps instead of cutting off.
struct InsightsText: View {
    let text: String
    var font: Font = NeoStyle.caption
    var color: Color = StrandPalette.textSecondary

    init(_ text: String, font: Font = NeoStyle.caption, color: Color = StrandPalette.textSecondary) {
        self.text = text
        self.font = font
        self.color = color
    }

    var body: some View {
        Text(text).font(font).foregroundStyle(color)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A name over a fat bar, its value at the right.
struct InsightsMeter: View {
    let title: String
    let value: String
    let fraction: Double
    let color: Color
    var track: Color = NeoStyle.track
    var height: CGFloat = 34

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                Spacer(minLength: MovaMetrics.space2)
                Text(value).monospacedDigit()
            }
            .font(NeoStyle.button)
            .foregroundStyle(StrandPalette.textPrimary)
            NeoCompareBar(fraction, color: color, track: track, height: height)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The line between two rows of one white block.
struct InsightsRule: View {
    var color: Color = NeoStyle.track
    var body: some View {
        Capsule().fill(color).frame(height: 2).accessibilityHidden(true)
    }
}

/// An outline icon on a round spot.
struct InsightsDisc: View {
    let symbol: String
    var fill: Color = NeoStyle.trackOnHue
    var color: Color = StrandPalette.textPrimary
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(fill, in: Circle())
            .accessibilityHidden(true)
    }
}

/// One choice of several. Filled when chosen.
struct InsightsChip: View {
    let title: String
    let chosen: Bool
    var fill: Color = NeoStyle.trackOnHue
    let action: () -> Void

    var body: some View {
        Button {
            StrandHaptic.selection.play()
            action()
        } label: {
            Text(title).font(NeoStyle.button)
                .foregroundStyle(chosen ? StrandPalette.surfaceRaised : StrandPalette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: NeoStyle.minHitTarget)
                .background(chosen ? StrandPalette.textPrimary : fill, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// Side by side, or stacked once the text is large.
struct InsightsRow<Content: View>: View {
    var spacing: CGFloat = MovaMetrics.space2
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
            : AnyLayout(HStackLayout(spacing: spacing))
        layout { content }
    }
}

/// While a page reads its data, and when it has nothing yet: a title and what to do about it.
struct InsightsNotice: View {
    let title: String
    let text: String
    var symbol = "info"
    var hue: NeoHue = .plain

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            InsightsDisc(symbol: symbol, fill: hue == .plain ? NeoStyle.track : NeoStyle.trackOnHue)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                InsightsText(text, font: NeoStyle.body)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .neoBlock(hue)
        .accessibilityElement(children: .combine)
    }
}

/// A quiet paragraph under a block, on the page itself.
struct InsightsNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { InsightsText(text).padding(.horizontal, MovaMetrics.space1) }
}

/// The way on to another page, as a whole block.
struct InsightsLinkLabel: View {
    let symbol: String
    let title: String
    let note: String

    var body: some View {
        HStack(spacing: 14) {
            InsightsDisc(symbol: symbol, fill: NeoStyle.track)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                InsightsText(note)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(.subheadline, weight: .bold))
                .foregroundStyle(StrandPalette.textPrimary).accessibilityHidden(true)
        }
        .neoBlock()
        .accessibilityElement(children: .combine)
    }
}
