import SwiftUI
import StrandDesign

// MARK: - MOVA data pages: shared pieces
//
// Small parts the Devices, Data sources, Apple Health, Mi Band, Backup and Limitations pages have in common.

/// A page's blocks, close together under the shared header.
struct DataPage<Content: View>: View {
    let title: LocalizedStringKey
    var note: LocalizedStringKey?
    var onRefresh: (() async -> Void)?
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScreenScaffold(title: title, subtitle: note, onRefresh: onRefresh, topBackground: liquidScaffoldSky()) {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) { content() }
        }
    }
}

/// A coloured spot, a name with its line, and something at the right. The right side drops underneath when the
/// text is large.
struct DataHead<Trailing: View>: View {
    let symbol: String
    var hue: NeoHue = .charge
    let title: String
    var note: String?
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: MovaMetrics.space3))
            : AnyLayout(HStackLayout(spacing: MovaMetrics.space3))
        layout {
            HStack(spacing: MovaMetrics.space3) {
                NeoSpot(symbol, hue: hue, size: 44)
                SettingsWords(title: title, note: note)
            }
            .accessibilityElement(children: .combine)
            trailing().layoutPriority(1)
        }
    }
}

extension DataHead where Trailing == EmptyView {
    init(symbol: String, hue: NeoHue = .charge, title: String, note: String? = nil) {
        self.init(symbol: symbol, hue: hue, title: title, note: note) { EmptyView() }
    }
}

/// A short word in a pill: a state, or a count.
struct DataTag: View {
    let text: String
    var fill: Color = StrandPalette.surfaceRaised
    var ink: Color = StrandPalette.textPrimary

    init(_ text: String, fill: Color = StrandPalette.surfaceRaised, ink: Color = StrandPalette.textPrimary) {
        self.text = text
        self.fill = fill
        self.ink = ink
    }

    var body: some View {
        Text(text).font(NeoStyle.label).foregroundStyle(ink)
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, 10)
            .frame(minHeight: 28)
            .background(fill, in: Capsule())
    }
}

/// Two tiles of the same height side by side, one above the other when the text is large.
struct DataPair<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if textSize.isAccessibilitySize {
            VStack(spacing: 10) { content() }
        } else {
            HStack(alignment: .top, spacing: 10) { content() }.fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Columns of tiles, fewer when the text is large.
struct DataGrid<Content: View>: View {
    var columns = 2
    @ViewBuilder var content: () -> Content
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let across = textSize.isAccessibilitySize ? 1 : columns
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: across),
                  spacing: 10) { content() }
    }
}

/// White words on a solid colour, as one block.
struct DataSolidBlock: ViewModifier {
    let hue: NeoHue
    func body(content: Content) -> some View {
        content.foregroundStyle(Color.white)
            .padding(NeoStyle.blockPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hue.solid, in: RoundedRectangle(cornerRadius: NeoStyle.blockRadius, style: .continuous))
    }
}

extension View {
    func dataSolid(_ hue: NeoHue) -> some View { modifier(DataSolidBlock(hue: hue)) }

    /// The quiet grey block, for things that are off, gone or beside the point.
    func dataQuiet(radius: CGFloat = NeoStyle.blockRadius, padding: CGFloat = MovaMetrics.space4) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(NeoStyle.track, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// Names down the side, a few numbers across. Used under graphs.
struct DataTable: View {
    struct Line: Identifiable {
        let name: String
        let cells: [String]
        var id: String { name }
    }

    let heads: [String]
    let lines: [Line]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: MovaMetrics.space2, verticalSpacing: 10) {
            GridRow {
                Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                ForEach(Array(heads.enumerated()), id: \.offset) { _, head in
                    Text(head).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .accessibilityHidden(true)
            ForEach(lines) { line in
                GridRow {
                    Text(line.name).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    ForEach(Array(line.cells.enumerated()), id: \.offset) { _, cell in
                        Text(cell).font(NeoStyle.rowNumber).monospacedDigit()
                            .foregroundStyle(StrandPalette.textPrimary)
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(line.name)
                .accessibilityValue(zip(heads, line.cells).map { "\($0) \($1)" }.joined(separator: ", "))
            }
        }
    }
}

/// Numbered steps, each number on its own spot.
struct DataSteps: View {
    let steps: [String]
    var hue: NeoHue = .charge

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1)").font(NeoStyle.name).monospacedDigit().foregroundStyle(Color.white)
                        .frame(minWidth: 28, minHeight: 28)
                        .background(hue.solid, in: Circle())
                    Text(step).font(NeoStyle.body).foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// A short button that keeps its own width, so three fit across a block.
struct DataShortButton: ButtonStyle {
    var fill: Color = StrandPalette.surfaceRaised
    var ink: Color = StrandPalette.textPrimary
    var wide = false
    @Environment(\.isEnabled) private var isEnabled

    static var dark: DataShortButton { .init(fill: StrandPalette.textPrimary, ink: StrandPalette.surfaceRaised) }
    static var danger: DataShortButton { .init(ink: NeoHue.heart.strong) }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(NeoStyle.name).foregroundStyle(ink)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 13)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: NeoStyle.minHitTarget)
            .background(fill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
