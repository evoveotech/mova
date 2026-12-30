import SwiftUI
import StrandDesign

// MARK: - Pieces shared by the Breathe, Intervals, HRV reading and Hydration pages

enum BreatheType {
    static let word = Font.system(size: 42, weight: .semibold)
    static let phase = Font.system(size: 34, weight: .semibold)
    static let wide = Font.system(.body, weight: .bold)
}

/// A scrolling page whose first section can sit on a block of colour that runs up behind the status bar.
struct BreathePage<Top: View, Rest: View>: View {
    /// nil leaves the first section on the page's own background.
    let color: Color?
    @ViewBuilder let top: () -> Top
    @ViewBuilder let rest: () -> Rest
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        ScrollView {
            VStack(spacing: MovaMetrics.space3) {
                column(top)
                    .padding(.top, MovaMetrics.space6)
                    .padding(.bottom, color == nil ? 0 : MovaMetrics.space6)
                    .background {
                        if let color {
                            // Reaches far above the page, so pulling down never uncovers its top edge.
                            UnevenRoundedRectangle(bottomLeadingRadius: 36, bottomTrailingRadius: 36, style: .continuous)
                                .fill(color).padding(.top, -1200)
                        }
                    }
                column(rest)
            }
            .padding(.bottom, MovaMetrics.tabBarClearance)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
        .neoPage()
    }

    private func column<V: View>(_ content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) { content() }
            .padding(.horizontal, MovaMetrics.screenHPadding)
            .frame(maxWidth: width == .regular ? 700 : .infinity, alignment: .leading)
            .frame(maxWidth: .infinity)
    }
}

/// The page's title row, with the round back button when the page was opened from another one.
struct BreatheHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    var ink: Color = StrandPalette.textPrimary
    /// A page shown as a sheet has no bar of its own, so it always offers the way back.
    var alwaysBack = false
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.neoShowsBack) private var showsBack
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let back = showsBack || alwaysBack
        HStack(spacing: MovaMetrics.space3) {
            if back { NeoIconButton(symbol: "chevron.left", label: "Back") { dismiss() } }
            Text(title).font(back ? NeoStyle.headline : NeoStyle.screenTitle).foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing()
        }
        .frame(minHeight: NeoStyle.minHitTarget)
        .padding(.top, showsBack ? -MovaMetrics.space3 : 0)
    }
}

extension BreatheHeader where Trailing == EmptyView {
    init(title: LocalizedStringKey, ink: Color = StrandPalette.textPrimary, alwaysBack: Bool = false) {
        self.init(title: title, ink: ink, alwaysBack: alwaysBack) { EmptyView() }
    }
}

/// One choice out of a few, as a white capsule with the chosen one filled in.
struct BreathePills<Value: Hashable>: View {
    let name: LocalizedStringKey
    let values: [Value]
    @Binding var selection: Value
    let label: (Value) -> String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(values, id: \.self) { value in
                let on = value == selection
                Button { selection = value } label: {
                    Text(label(value)).font(NeoStyle.button)
                        .foregroundStyle(on ? StrandPalette.surfaceRaised : StrandPalette.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, minHeight: NeoStyle.minHitTarget)
                        .background(on ? StrandPalette.textPrimary : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(StrandPalette.surfaceRaised, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}

/// A short state word on a small capsule.
struct BreatheTag: View {
    let text: String
    var fill: Color = StrandPalette.surfaceRaised

    init(_ text: String, fill: Color = StrandPalette.surfaceRaised) {
        self.text = text
        self.fill = fill
    }

    var body: some View {
        Text(text).font(Font.system(.footnote, weight: .bold)).foregroundStyle(StrandPalette.textPrimary)
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(fill, in: Capsule())
    }
}

/// Quiet text straight on the page.
struct BreatheNote: View {
    let text: Text
    var font = NeoStyle.caption

    init(_ text: LocalizedStringKey, font: Font = NeoStyle.caption) {
        self.text = Text(text)
        self.font = font
    }

    init(verbatim text: String, font: Font = NeoStyle.caption) {
        self.text = Text(verbatim: text)
        self.font = font
    }

    var body: some View {
        text.font(font).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, MovaMetrics.space1)
    }
}

/// A block with a heading and a line, for a state the wearer should know about.
struct BreatheState: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    var hue: NeoHue = .warm

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            Text(message).font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .neoBlock(hue)
        .accessibilityElement(children: .combine)
    }
}

/// The tall capsule buttons under a page's main picture.
struct BreatheWideStyle: ButtonStyle {
    enum Kind { case dark, light, stop }
    var kind: Kind = .dark
    var fills = true
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(BreatheType.wide)
            .foregroundStyle(kind == .dark ? StrandPalette.surfaceRaised : kind == .light ? StrandPalette.textPrimary : .white)
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, MovaMetrics.space5)
            .frame(maxWidth: fills ? .infinity : nil, minHeight: 56)
            .background(kind == .dark ? StrandPalette.textPrimary : kind == .light ? StrandPalette.surfaceRaised
                            : NeoHue.heart.solid, in: Capsule())
            .opacity(!enabled ? StrandPalette.disabledOpacity : configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}

/// Side by side, or stacked once the reader's text no longer fits that way.
struct BreatheRow<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
            : AnyLayout(HStackLayout(spacing: spacing))
        layout { content() }
    }
}

/// The wearer's character, sized by its width.
struct BreatheCharacter: View {
    let mood: CharacterMood
    let width: CGFloat
    @AppStorage(NeoCharacter.storageKey) private var characterRaw = NeoCharacter.goose.rawValue

    var body: some View {
        let size = NeoTopper.size(width)
        CharacterView(.resolve(characterRaw), mood: mood)
            .frame(width: size.width, height: size.height)
            .accessibilityHidden(true)
    }
}
