import SwiftUI

// MARK: - MovaButton — the unified button system (Design Reset, 2026-06-22)
//
// One button, four kinds, no glow. Beauty comes from a crisp filled accent, honest
// surface fills, restrained spacing and a subtle press — never neon, bloom or a halo.
// Every colour is a token from `StrandPalette`; every dimension reads off `MovaMetrics`.
//
// Two front doors:
//   • `MovaButton("Save", kind: .primary) { … }`     — the convenience view.
//   • `Button("Save") { … }.buttonStyle(MovaButtonStyle(.primary))`  — adopt on an
//     existing Button (e.g. a Menu/role button) without rewriting it.
//
// Labels are sentence-case (never ALL CAPS), single line, optical-centred with the
// optional leading icon as one unit, and degrade gracefully under Reduce Motion (the
// press scale drops; only the dim remains).

/// The four button roles. Colour + emphasis differ; geometry is identical across all four.
public enum MovaButtonKind: Sendable {
    /// Filled accent (blue), white label — the one primary action on a screen.
    case primary
    /// Raised-surface fill, primary-text label, hairline edge — secondary actions.
    case secondary
    /// No fill, accent label — low-emphasis / inline actions.
    case tertiary
    /// Filled critical (red), white label — destructive / irreversible actions.
    case destructive
}

// MARK: - Shared geometry / resolved styling

/// Fixed geometry shared by the convenience view and the ButtonStyle so the two paths
/// are pixel-identical. The single source of truth for button shape.
public enum MovaButtonMetrics {
    /// Standard control height (48) — also the source for the min hit target floor.
    public static let height: CGFloat = MovaMetrics.controlHeight
    /// Corner radius: a capsule in the Neo design, softer than a card (14) in the classic design.
    public static var cornerRadius: CGFloat { NeoDesign.enabled ? height / 2 : 14 }
    /// Horizontal label inset.
    public static let hPadding: CGFloat = 18
    /// Spacing between a leading icon and the label.
    public static let iconSpacing: CGFloat = 8
    /// Label tracking — a hair of openness on the semibold face.
    public static let tracking: CGFloat = 0.2
    /// Apple's minimum touch target. The button never reports a hit area below this.
    public static let minHitTarget: CGFloat = 44
    /// Pressed scale (spec: subtle 0.97). Reduce-Motion collapses this to 1 (dim only).
    public static let pressedScale: CGFloat = 0.97
    /// Pressed dim — a slight opacity drop, applied in BOTH motion modes.
    public static let pressedOpacity: Double = 0.82
    /// Disabled dim, shared so call sites don't invent their own.
    public static let disabledOpacity: Double = 0.4
}

/// Resolves a `MovaButtonKind` to its concrete fill / label / border tokens. Internal
/// so the fill model stays in one place; both the style and the view read from here.
struct MovaButtonAppearance {
    let fill: Color?          // nil = no fill (tertiary)
    let label: Color
    let border: Color?        // nil = no hairline edge
    let usesPanelSurface: Bool

    init(_ kind: MovaButtonKind, on surface: NeoHue?) {
        border = nil
        usesPanelSurface = false
        switch kind {
        case .primary:
            fill = StrandPalette.textPrimary
            label = StrandPalette.surfaceRaised
        case .secondary:
            fill = NeoHue.controlFill(on: surface)
            label = StrandPalette.textPrimary
        case .tertiary:
            fill = nil
            label = StrandPalette.textPrimary
        case .destructive:
            fill = NeoHue.heart.solid
            label = .white
        }
    }
    init(_ kind: MovaButtonKind) {
        switch kind {
        case .primary:
            fill = StrandPalette.accent
            label = StrandPalette.goldDeepText   // designated crisp white for text on accent fills
            border = nil
            usesPanelSurface = false
        case .secondary:
            fill = nil
            label = StrandPalette.textPrimary
            border = nil
            usesPanelSurface = true
        case .tertiary:
            fill = nil
            label = StrandPalette.accent
            border = nil
            usesPanelSurface = false
        case .destructive:
            fill = StrandPalette.statusCritical
            label = StrandPalette.goldDeepText   // crisp white on the critical fill
            border = nil
            usesPanelSurface = false
        }
    }
}

// MARK: - The crisp background (no glow, ever)

/// The flat, glow-free button background: a filled (or unfilled) rounded rect with an
/// optional hairline edge. No shadow, no blur halo, no additive bloom — restraint only.
private struct MovaButtonBackground: View {
    let appearance: MovaButtonAppearance

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MovaButtonMetrics.cornerRadius, style: .continuous)
        ZStack {
            if appearance.usesPanelSurface {
                MovaPanelSurface(cornerRadius: MovaButtonMetrics.cornerRadius)
            }
            if let fill = appearance.fill {
                shape.fill(fill)
            }
            if let border = appearance.border {
                shape.strokeBorder(border, lineWidth: 1)
            }
        }
    }
}

// MARK: - ButtonStyle (adopt on any existing Button)

/// Apply the MOVA button look to ANY `Button` — e.g. a role/`Menu` button you can't
/// replace with `MovaButton`. Honours Reduce Motion: the press scale drops to a dim-only
/// state. Pixel-identical to `MovaButton` since both share `MovaButtonMetrics`/appearance.
public struct MovaButtonStyle: ButtonStyle {
    private let kind: MovaButtonKind
    private let fullWidth: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    public init(_ kind: MovaButtonKind = .primary, fullWidth: Bool = false) {
        self.kind = kind
        self.fullWidth = fullWidth
    }

    public func makeBody(configuration: Configuration) -> some View {
        if NeoDesign.enabled {
        MovaButtonFace(configuration: configuration, kind: kind, fullWidth: fullWidth)
        } else {
        let appearance = MovaButtonAppearance(kind)
        let pressed = configuration.isPressed
        // Reduce Motion: no scale, dim only. Otherwise subtle scale + dim.
        let scale: CGFloat = (pressed && !reduceMotion) ? MovaButtonMetrics.pressedScale : 1
        let opacity: Double = pressed ? MovaButtonMetrics.pressedOpacity : 1

        configuration.label
            .labelStyle(.titleAndIcon)
            .font(StrandFont.headline.weight(.semibold))
            .tracking(MovaButtonMetrics.tracking)
            .lineLimit(1)
            .minimumScaleFactor(0.9)
            .foregroundStyle(appearance.label)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .padding(.horizontal, MovaButtonMetrics.hPadding)
            .frame(height: MovaButtonMetrics.height)
            .frame(minHeight: MovaButtonMetrics.minHitTarget)
            .contentShape(Rectangle())
            .background(MovaButtonBackground(appearance: appearance))
            .clipShape(RoundedRectangle(cornerRadius: MovaButtonMetrics.cornerRadius, style: .continuous))
            .opacity(isEnabled ? opacity : MovaButtonMetrics.disabledOpacity)
            .scaleEffect(scale)
            .animation(reduceMotion ? nil : StrandMotion.interactive, value: pressed)
        }
    }
}

/// The iPhone button's look, as a view so every house button style can share it and still read the environment.
struct MovaButtonFace: View {
    let configuration: ButtonStyleConfiguration
    let kind: MovaButtonKind
    let fullWidth: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.neoSurfaceHue) private var surface

    var body: some View {
        let look = MovaButtonAppearance(kind, on: surface), pressed = configuration.isPressed
        configuration.label
            .labelStyle(.titleAndIcon)
            .font(NeoStyle.button)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.75)
            .foregroundStyle(look.label)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .padding(.horizontal, MovaButtonMetrics.hPadding)
            .padding(.vertical, MovaMetrics.space2)
            .frame(minHeight: MovaButtonMetrics.height)
            .background(look.fill ?? .clear, in: Capsule())
            .contentShape(Capsule())
            .opacity(!isEnabled ? MovaButtonMetrics.disabledOpacity : pressed ? MovaButtonMetrics.pressedOpacity : 1)
            .scaleEffect(pressed && !reduceMotion ? MovaButtonMetrics.pressedScale : 1)
            .animation(reduceMotion ? nil : StrandMotion.interactive, value: pressed)
    }
}

// MARK: - MovaButton (the convenience view)

/// The unified button. A title (sentence-case `LocalizedStringKey`), an optional leading
/// SF Symbol, a `MovaButtonKind`, an optional `fullWidth`, and an action. Crisp, flat,
/// glow-free; subtle press; 44pt hit floor; Reduce-Motion aware.
///
/// ```swift
/// MovaButton("Save changes", systemImage: "checkmark", kind: .primary, fullWidth: true) {
///     save()
/// }
/// ```
public struct MovaButton: View {
    private let title: LocalizedStringKey
    private let systemImage: String?
    private let kind: MovaButtonKind
    private let fullWidth: Bool
    private let action: () -> Void

    public init(
        _ title: LocalizedStringKey,
        systemImage: String? = nil,
        kind: MovaButtonKind = .primary,
        fullWidth: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.kind = kind
        self.fullWidth = fullWidth
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            // The ButtonStyle owns the chrome (fill / colour / press / padding). The label here is
            // just the icon + word as one centred unit at the exact 8pt token spacing. When there's
            // no icon the HStack holds a single Text, so the word sits dead-centre with no phantom gap.
            HStack(spacing: MovaButtonMetrics.iconSpacing) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .imageScale(.medium)  // optically centres to the cap height of the label
                }
                Text(title)
            }
        }
        .buttonStyle(MovaButtonStyle(kind, fullWidth: fullWidth))
    }
}

#if DEBUG
#Preview("MovaButton") {
    ScrollView {
        VStack(spacing: MovaMetrics.rowSpacing) {
            MovaButton("Primary action", systemImage: "checkmark", kind: .primary) {}
            MovaButton("Secondary action", systemImage: "square.and.arrow.up", kind: .secondary) {}
            MovaButton("Tertiary action", kind: .tertiary) {}
            MovaButton("Delete recording", systemImage: "trash", kind: .destructive) {}

            Divider().overlay(StrandPalette.hairline)

            MovaButton("Full-width primary", systemImage: "bolt.fill", kind: .primary, fullWidth: true) {}
            MovaButton("Full-width secondary", kind: .secondary, fullWidth: true) {}

            // Adopting the style on a vanilla Button.
            Button("Adopted via MovaButtonStyle") {}
                .buttonStyle(MovaButtonStyle(.secondary, fullWidth: true))

            MovaButton("Disabled", kind: .primary) {}
                .disabled(true)
        }
        .screenPadding()
        .padding(.vertical, MovaMetrics.space6)
    }
    .frame(width: 380, height: 560)
    .background(StrandPalette.surfaceBase)
    .preferredColorScheme(.dark)
}
#endif
