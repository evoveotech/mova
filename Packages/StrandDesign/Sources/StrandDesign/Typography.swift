import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Strand Typography (§9.2)
//
// SF Rounded follows the supplied reference's friendly Apple-native geometry. Tabular digits keep live
// metrics stable, while named text styles retain Dynamic Type scaling. SF Mono remains reserved for logs.
//
// All numeric styles use `.monospacedDigit()` so live values don't reflow.

public enum StrandFont {

    // MARK: Family

    /// The Neo iPhone design uses the plain system face with sentence-case labels, like its Today, Sleep
    /// and Trends tabs. The classic design (and the Mac, always) keeps the rounded face.
    static var design: Font.Design { NeoDesign.enabled ? .default : .rounded }

    private static func roundedSystem(_ size: CGFloat, weight: Font.Weight) -> Font {
        #if canImport(UIKit)
        // `Font.system(size:)` is FIXED — it never responds to Dynamic Type, which left every score
        // numeral (the dominant on-screen text) frozen for low-vision users while only named-style
        // labels scaled (NFR-003). Route through UIFontMetrics like overlineScaled does: the font
        // carries its metrics and re-resolves when the category changes, anchored to the named text
        // style nearest its size so large display numbers grow on the large-title curve.
        let base = UIFont.systemFont(ofSize: size, weight: uiWeight(weight))
        let descriptor = base.fontDescriptor.withDesign(labelDesign) ?? base.fontDescriptor
        let resolved = UIFont(descriptor: descriptor, size: size)
        return Font(UIFontMetrics(forTextStyle: textStyle(for: size)).scaledFont(for: resolved))
        #else
        // macOS has no Dynamic Type — fixed sizing is correct there.
        return .system(size: size, weight: weight, design: design)
        #endif
    }

    // MARK: Scale (§9.2)

    /// Display 64–80 / Semibold — the gauge score number. Helvetica Neue 600 with tight
    /// tracking (≈ -0.04em), tabular digits so a changing value never reflows.
    public static func display(_ size: CGFloat = 72) -> Font {
        roundedSystem(size, weight: .semibold).monospacedDigit()
    }

    /// The tight tracking for big display numbers (≈ -0.04em). Apply alongside
    /// `display(_:)` at the use site, e.g. `.tracking(StrandFont.displayTracking(72))`.
    public static func displayTracking(_ size: CGFloat = 72) -> CGFloat {
        -size * 0.04
    }

    /// A Helvetica-Neue numeric style at an arbitrary size/weight — the house
    /// numeral. Tabular so live values align. Use anywhere a score/number is shown.
    public static func rounded(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        roundedSystem(size, weight: weight).monospacedDigit()
    }

    /// Title1 28 / Bold. Scales with Dynamic Type.
    public static let title1 = Font.system(.title, design: design, weight: .bold)

    /// Title2 22 / Semibold. Scales with Dynamic Type.
    public static let title2 = Font.system(.title2, design: design, weight: .semibold)

    /// Headline 17 / Semibold. Scales with Dynamic Type.
    public static let headline = Font.system(.headline, design: design, weight: .semibold)

    /// Body 15 / Regular. Scales with Dynamic Type.
    public static let body = Font.system(.body, design: design, weight: .regular)

    /// Subhead 13. Scales with Dynamic Type.
    public static let subhead = Font.system(.subheadline, design: design, weight: .regular)

    /// Caption 12. Scales with Dynamic Type.
    public static let caption = Font.system(.caption, design: design, weight: .regular)

    /// Footnote 11. Scales with Dynamic Type.
    public static let footnote = Font.system(.footnote, design: design, weight: .regular)

    /// Overline 11 / Semibold, +1.4 tracking (apply `.tracking(1.4)` at use site;
    /// `overlineText(_:)` does it for you). Sparing ALL-CAPS labels. Scales with Dynamic Type.
    ///
    /// Also the face for compact status copy in constrained chrome (the Today header's sync capsule),
    /// used there WITHOUT the tracking — that is sentence case, not an overline, and the letter-spacing
    /// is what makes an overline read as one.
    public static var overline: Font {
        Font.system(NeoDesign.enabled ? .footnote : .caption2, design: design, weight: .semibold)
    }

    /// `overline` at a custom point size — same Helvetica face, weight and Dynamic-Type scaling
    /// (relativeTo `.caption2`), just smaller. Passing 11 returns exactly `.overline`. Lets a caller
    /// shrink an ALL-CAPS label to fit a small container without losing accessibility text-scaling.
    public static func overlineScaled(_ size: CGFloat) -> Font {
        #if canImport(UIKit)
        let base = UIFont.systemFont(ofSize: size, weight: .semibold)
        let descriptor = base.fontDescriptor.withDesign(labelDesign) ?? base.fontDescriptor
        let rounded = UIFont(descriptor: descriptor, size: size)
        return Font(UIFontMetrics(forTextStyle: .caption2).scaledFont(for: rounded))
        #elseif canImport(AppKit)
        let base = NSFont.systemFont(ofSize: size, weight: .semibold)
        guard let descriptor = base.fontDescriptor.withDesign(labelDesign),
              let rounded = NSFont(descriptor: descriptor, size: size) else {
            return Font(base)
        }
        return Font(rounded)
        #else
        return roundedSystem(size, weight: .semibold)
        #endif
    }

    /// Mono 13 (SF Mono) — raw / log views. Tabular by nature.
    public static let mono = Font.system(size: 13, weight: .regular, design: .monospaced)

    // MARK: Numeric variants (tabular digits)

    /// A numeric style at an arbitrary size/weight, for live values — Helvetica
    /// Neue, tabular digits. This is the tile/value numeral.
    public static func number(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        roundedSystem(size, weight: weight).monospacedDigit()
    }

    /// Helvetica-Neue body number — for inline live values that should align. Scales with Dynamic
    /// Type alongside its sibling `body`/`caption` labels so a value and its label stay matched.
    public static let bodyNumber = Font.system(.body, design: design, weight: .medium).monospacedDigit()

    /// Helvetica-Neue caption number — for small live values (sparklines, chips). Scales with Dynamic Type.
    public static let captionNumber = Font.system(.caption, design: design, weight: .medium).monospacedDigit()

    /// Mono at an arbitrary size.
    public static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    #if canImport(UIKit)
    private static var labelDesign: UIFontDescriptor.SystemDesign { NeoDesign.enabled ? .default : .rounded }

    /// `Font.Weight` → `UIFont.Weight` for the UIFontMetrics path in `roundedSystem`.
    private static func uiWeight(_ weight: Font.Weight) -> UIFont.Weight {
        switch weight {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        default: return .regular
        }
    }

    /// The named text style whose default size is nearest `size` — the scaling-curve anchor for
    /// `roundedSystem`, so a 72pt gauge numeral follows the generous large-title curve while a 13pt
    /// tile value follows subheadline's modest one.
    private static func textStyle(for size: CGFloat) -> UIFont.TextStyle {
        switch size {
        case 34...: return .largeTitle
        case 28..<34: return .title1
        case 22..<28: return .title2
        case 20..<22: return .title3
        case 17..<20: return .headline
        case 15..<17: return .body
        case 13..<15: return .callout
        case 12..<13: return .subheadline
        case 11..<12: return .footnote
        case 10..<11: return .caption1
        default: return .caption2
        }
    }
    #elseif canImport(AppKit)
    private static let labelDesign: NSFontDescriptor.SystemDesign = .rounded
    #endif

    /// The recommended tracking for overline text (wide ALL-CAPS labels, ≈ 0.13em).
    public static let overlineTracking: CGFloat = labelTracking(0.45)

    /// Letter-spacing for a small label: as given where labels are capitals, none where they are sentences.
    public static func labelTracking(_ capitals: CGFloat) -> CGFloat {
        NeoDesign.enabled ? 0 : capitals
    }

    /// Whether small labels are set in capitals under the active design.
    public static var labelsAreCapitals: Bool { !NeoDesign.enabled }
}

// MARK: - Text helpers

public extension View {
    /// Capitals where this platform sets small labels in capitals, otherwise as written.
    func labelCase() -> some View { textCase(StrandFont.labelsAreCapitals ? .uppercase : nil) }
}

public extension String {
    /// A small label in this platform's case.
    ///
    /// Many labels are stored (and translated) in capitals already. Those become sentences on iPhone, with
    /// abbreviations left alone; anything that is not all capitals is returned as written.
    var labelCased: String {
        guard !StrandFont.labelsAreCapitals else { return uppercased() }
        guard self == uppercased() else { return self }
        let words = split(separator: " ", omittingEmptySubsequences: false).enumerated().map { i, word -> String in
            if StrandLabel.abbreviations.contains(word.trimmingCharacters(in: .punctuationCharacters)) { return String(word) }
            return i == 0 ? word.prefix(1) + word.dropFirst().lowercased() : word.lowercased()
        }
        return words.joined(separator: " ")
    }
}

enum StrandLabel {
    static let abbreviations: Set<String> = ["HR", "HRV", "RMSSD", "RSA", "MOVA", "WHOOP", "ECG", "PDF", "BPM", "CTL", "ATL", "TSB"]
}

public extension Text {
    /// Style as an overline label: ALL-CAPS, bold, +1.4 tracking, tertiary text.
    func strandOverline() -> some View {
        self.font(StrandFont.overline)
            .tracking(StrandFont.overlineTracking)
            .labelCase()
            .foregroundStyle(StrandPalette.textSecondary)
    }
}

public extension View {
    /// Convenience: an overline-styled label string.
    static func strandOverline(_ string: String) -> some View {
        Text(string).strandOverline()
    }
}

#if DEBUG
#Preview("Typography") {
    ScrollView {
        VStack(alignment: .leading, spacing: 18) {
            Text("88").font(StrandFont.display(72)).tracking(StrandFont.displayTracking(72)).foregroundStyle(StrandPalette.textPrimary)
            Text("Title 1 / Bold 28").font(StrandFont.title1).foregroundStyle(StrandPalette.textPrimary)
            Text("Title 2 / Semibold 22").font(StrandFont.title2).foregroundStyle(StrandPalette.textPrimary)
            Text("Headline / Semibold 17").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
            Text("Body / Regular 15 — the thread of you, read in full.")
                .font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
            Text("Subhead 13").font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
            Text("Caption 12").font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
            Text("Footnote 11").font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            Text("Overline").strandOverline()
            Text("0xAA 41 00 1c crc32=f3a1  mono 13").font(StrandFont.mono).foregroundStyle(StrandPalette.textSecondary)
            HStack(spacing: 4) {
                Text("HRV").font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                Text("62").font(StrandFont.bodyNumber).foregroundStyle(StrandPalette.textPrimary)
                Text("ms").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .frame(width: 520, height: 620)
    .background(StrandPalette.surfaceBase)
    .preferredColorScheme(.dark)
}
#endif
