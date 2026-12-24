import SwiftUI
import StrandDesign

// MARK: - MOVA Health: shared pieces

/// Catalogue copy with the app's present name and no long dashes.
func healthText(_ text: String) -> String {
    text.neoNamed.replacingOccurrences(of: " — ", with: ", ").replacingOccurrences(of: " – ", with: ", ")
}

struct HealthTag: View {
    let text: String
    var fill: Color = StrandPalette.surfaceRaised
    var ink: Color = StrandPalette.textPrimary
    init(_ text: String, fill: Color = StrandPalette.surfaceRaised, ink: Color = StrandPalette.textPrimary) {
        self.text = text
        self.fill = fill
        self.ink = ink
    }

    var body: some View {
        Text(text).font(NeoStyle.unit).foregroundStyle(ink)
            .multilineTextAlignment(.center)
            .padding(.horizontal, MovaMetrics.space3)
            .padding(.vertical, 6)
            .background(fill, in: RoundedRectangle(cornerRadius: MovaMetrics.space4, style: .continuous))
    }
}

/// Words that lead somewhere, with their arrow. The label only.
struct HealthGo: View {
    let text: String
    var symbol = "chevron.right"
    init(_ text: String, symbol: String = "chevron.right") { self.text = text; self.symbol = symbol }

    var body: some View {
        HStack(spacing: 6) {
            Text(text).font(NeoStyle.name).multilineTextAlignment(.leading)
            Image(systemName: symbol).font(NeoStyle.unit).accessibilityHidden(true)
        }
        .foregroundStyle(StrandPalette.textPrimary)
        .frame(minHeight: NeoStyle.minHitTarget)
        .contentShape(Rectangle())
    }
}

/// A row of rounded blocks filled up to a share, the last one part-filled.
struct HealthSegments: View {
    let fraction: Double
    let color: Color
    var count = 10
    var height: CGFloat = 22

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<count, id: \.self) { i in
                let part = min(1, max(0, fraction * Double(count) - Double(i)))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        NeoStyle.trackOnHue
                        color.frame(width: geo.size.width * part)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: min(10, height / 2), style: .continuous))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Quiet text inside or under a block.
struct HealthWords: View {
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
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Something at each end of a line, stacked when the text is large.
struct HealthEnds<Leading: View, Trailing: View>: View {
    var alignment: VerticalAlignment = .top
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if textSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: MovaMetrics.space2) { leading(); trailing() }
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: alignment, spacing: MovaMetrics.space3) {
                leading()
                Spacer(minLength: 0)
                trailing()
            }
        }
    }
}

/// Two tiles side by side at equal height, stacked when the text is large.
struct HealthPair<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if textSize.isAccessibilitySize {
            VStack(spacing: MovaMetrics.space3) { content() }
        } else {
            HStack(alignment: .top, spacing: MovaMetrics.space3) { content() }
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

enum HealthLayout {
    /// Moves labels apart so neighbours do not overlap, keeping their order and staying inside `width`.
    static func spread(_ wanted: [CGFloat], gap: CGFloat, width: CGFloat) -> [CGFloat] {
        let order = wanted.indices.sorted { wanted[$0] < wanted[$1] }
        var out = wanted
        var edge = gap / 2
        for i in order { out[i] = max(wanted[i], edge); edge = out[i] + gap }
        edge = width - gap / 2
        for i in order.reversed() { out[i] = min(out[i], edge); edge = out[i] - gap }
        return out
    }
}

/// The bin on a row that can be deleted. The label only.
struct HealthBin: View {
    var body: some View {
        Image(systemName: "trash").font(NeoStyle.name)
            .foregroundStyle(NeoHue.heart.strong)
            .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
            .background(NeoHue.heart.pale, in: Circle())
            .contentShape(Circle())
    }
}
