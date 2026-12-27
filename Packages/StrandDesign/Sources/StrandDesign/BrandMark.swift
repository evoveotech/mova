import SwiftUI

// MARK: - BrandMark — the MOVA logo mark (v4 "blue ring on ink")
//
// The app's identity glyph, rendered natively for use as a hero on onboarding,
// "about", and empty states. Mirrors the v4 app-icon mark (make_icon.py):
//
//   • a circular INK tile (Circle filled with the ink ramp, a faint top
//     sheen, and a 1px hairline rim), over which sits
//   • an OPEN BLUE ring — a ~324° arc with its gap at upper-left (~10–11
//     o'clock), flat brand blue, round-capped (a THICK stroke to match the
//     app icon), and
//   • a solid WHITE CORE DOT centred ("on-device core").
//
// Blue-on-ink, matching the v4 app icon in both light and dark mode.
//
// It reads as the "O" in MOVA and as a small echo of the hero recovery ring.
// CLEAN and flat by design: no bloom, no shadow, no glow — the ink tile does the
// depth via its gradient + sheen, the blue ring does the accent. Everything is
// driven off a single `size`, so the mark stays crisp from a 28pt list avatar up
// to a 120pt onboarding hero.

public struct BrandMark: View {

    /// Edge length of the square mark; everything scales from this.
    public var size: CGFloat

    public init(size: CGFloat = 120) {
        self.size = size
    }

    // The open ring sweeps 324° with its gap at upper-left — matching the app
    // icon exactly (arc starts at 252°, clockwise the long way round).
    private let spanDegrees: Double = 324
    private var startAngle: Angle { .degrees(252) }

    // Proportions derived from `size` so the mark is resolution-independent —
    // the same fractions the icon generator uses (ring outer 0.608·size,
    // stroke 0.128·size, core 0.18·size).
    private var ringWidth: CGFloat { size * 0.128 }         // THICK blue stroke (matches the icon)
    private var ringDiameter: CGFloat { size * 0.608 }      // outer diameter incl. stroke
    private var coreDiameter: CGFloat { size * 0.18 }       // centre core dot
    private var rimWidth: CGFloat { max(1, size * 0.008) }  // ~1px hairline rim

    public var body: some View {
        ZStack {
            navyTile
            goldRing
            coreDot
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("MOVA"))
        .accessibilityAddTraits(.isImage)
    }

    // MARK: Deep-navy tile

    /// The ink disc the blue mark sits on — the icon's ink ramp (lifted at the
    /// top, deeper at the bottom) with a faint cool top sheen and a soft
    /// hairline rim, matching the app icon. No shadow — flat and clean.
    private var navyTile: some View {
        Circle()
            .fill(
                LinearGradient(
                    colors: [Color(hex: "#171B24"), Color(hex: "#10131A")],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            // Faint cool top sheen — a soft light catch across the upper third (flat, no bloom).
            .overlay(
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#2A2F37").opacity(0.5), .clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
                    .opacity(0.6)
            )
            // 1px hairline rim so the disc reads cleanly on the navy canvas.
            .overlay(
                Circle().strokeBorder(StrandPalette.hairline, lineWidth: rimWidth)
            )
    }

    // MARK: Open blue ring

    /// The open 324° blue arc — flat brand blue (#367DE1, the icon's ring), not
    /// the theme charge colour: the mark is a fixed brand glyph in both modes.
    private var goldRing: some View {
        RecoveryArc(
            startAngle: startAngle,
            spanDegrees: spanDegrees,
            fraction: 1,
            lineWidth: ringWidth
        )
        .stroke(
            Color(hex: "#367DE1"),
            style: StrokeStyle(lineWidth: ringWidth, lineCap: .round)
        )
        .frame(width: ringDiameter, height: ringDiameter)
    }

    // MARK: Solid white core

    /// The "on-device core" — a solid white dot at the exact centre, completing the
    /// open-ring + core-dot lock-up.
    private var coreDot: some View {
        Circle()
            .fill(Color.white)
            .frame(width: coreDiameter, height: coreDiameter)
    }
}

#if DEBUG
#Preview("BrandMark — sizes") {
    VStack(spacing: 40) {
        BrandMark(size: 120)
        HStack(spacing: 28) {
            BrandMark(size: 72)
            BrandMark(size: 44)
            BrandMark(size: 28)
        }
    }
    .padding(48)
    .frame(width: 420, height: 460)
    .background(StrandPalette.surfaceBase)
    .preferredColorScheme(.dark)
}
#endif
