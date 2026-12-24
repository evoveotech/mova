import SwiftUI

// MARK: - MOVA visual foundation
//
// These tokens describe the visual treatment used by MOVA's existing views. They deliberately
// contain no navigation, state, or domain semantics: screens keep their current hierarchy and data
// bindings, while cards, gauges, typography, and chrome share one maintainable source of truth.

public enum MovaVisualStyle {
    // Neutral, low-chroma surfaces sampled from the supplied dark-mode reference.
    public static let canvas = Color(light: "#F3F4F6", dark: "#121518")
    public static let surface = Color(light: "#FFFFFF", dark: "#25292C")
    public static let surfaceTop = Color(light: "#FFFFFF", dark: "#31363A")
    public static let surfaceBottom = Color(light: "#F4F5F7", dark: "#25292C")
    public static let inset = Color(light: "#E8E9ED", dark: "#1F252A")

    public static let border = Color(light: "#D8DAE0", dark: "#1C1F22")
    public static let borderHighlight = Color(light: "#FFFFFF", dark: "#25292C")
    public static let divider = Color(light: "#E4E5E9", dark: "#1C1F22")

    public static let primaryText = Color(light: "#17181C", dark: "#FFFFFF")
    public static let secondaryText = Color(light: "#555861", dark: "#9AA4AC")
    public static let tertiaryText = Color(light: "#7D808A", dark: "#6B7177")

    public static let mint = Color(light: "#149A78", dark: "#60A0E0")
    public static let mintDeep = Color(light: "#0D765C", dark: "#4090E0")
    public static let mintGlow = Color(light: "#38C99E", dark: "#60A0E0")

    /// The Neo design's brand blue. Read only where the Neo layout applies; the classic design
    /// keeps mint.
    public static let brand = Color(light: "#2F6FDE", dark: "#7DB2FF")
    public static let brandDeep = Color(light: "#1F55B5", dark: "#4C8DF0")
    public static let brandGlow = Color(light: "#5B95F0", dark: "#9CC6FF")

    /// Neo cards take the block radius; the classic design keeps its established 22.
    public static var cardRadius: CGFloat { NeoDesign.enabled ? NeoStyle.blockRadius : 22 }
    public static let compactCardRadius: CGFloat = NeoStyle.tileRadius
    public static let compactRadius: CGFloat = 16
    public static let pillRadius: CGFloat = 999
    public static let pagePadding: CGFloat = 16
    public static let cardPadding: CGFloat = 16
    public static let itemGap: CGFloat = 12
    public static let sectionGap: CGFloat = 26
}

// MARK: - Tint to block colour

public extension NeoHue {
    /// The block colour closest to a tint, so callers that name a metric's colour get its coloured block.
    /// Greys, near-clear tints and nil stay `.plain`.
    static func closest(to tint: Color?) -> NeoHue {
        guard let tint else { return .plain }
        let c = ColorComponentCache.components(of: tint)
        let high = max(c.r, c.g, c.b), low = min(c.r, c.g, c.b), chroma = high - low
        guard c.a > 0.02, chroma > 0.15 else { return .plain }
        var angle = high == c.r ? (c.g - c.b) / chroma : high == c.g ? 2 + (c.b - c.r) / chroma : 4 + (c.r - c.g) / chroma
        angle *= 60
        if angle < 0 { angle += 360 }
        switch angle {
        case 12..<26:
            // The palette's rose sits a hair from Effort's orange, but it means heart or alert.
            let rose = ColorComponentCache.components(of: StrandPalette.metricRose)
            let same = abs(rose.r - c.r) + abs(rose.g - c.g) + abs(rose.b - c.b) < 0.03
            return same ? .heart : .effort
        case 26..<75:   return .warm
        case 75..<205:  return .oxygen
        case 205..<232: return .charge
        case 232..<253: return .rest
        case 253..<300: return .breath
        default:        return .heart
        }
    }
}

private struct NeoSurfaceHueKey: EnvironmentKey {
    static let defaultValue: NeoHue? = nil
}

extension EnvironmentValues {
    /// The colour of the card a control sits on, nil on the page itself. White controls turn grey on a
    /// white card, where they would otherwise disappear.
    var neoSurfaceHue: NeoHue? {
        get { self[NeoSurfaceHueKey.self] }
        set { self[NeoSurfaceHueKey.self] = newValue }
    }
}

extension NeoHue {
    /// A chip's fill: its own pale colour on white or on the page, white on a coloured block.
    func chipFill(on surface: NeoHue?) -> Color {
        if let surface, surface != .plain { return StrandPalette.surfaceRaised }
        return self == .plain ? Self.controlFill(on: surface) : pale
    }

    /// The quiet fill for a control on a card of the given colour.
    static func controlFill(on surface: NeoHue?) -> Color {
        surface == .plain ? NeoStyle.track : StrandPalette.surfaceRaised
    }
}

/// Shared card/panel treatment: one solid colour on iOS, gradient and soft elevation elsewhere.
/// On iOS `tint` picks the coloured block; elsewhere it stays a faint wash.
public struct MovaPanelSurface: View {
    public var tint: Color?
    public var cornerRadius: CGFloat
    public var elevated: Bool
    public var surfaceOpacity: Double
    #if !os(iOS)
    @Environment(\.colorScheme) private var scheme
    #endif

    public init(
        tint: Color? = nil,
        cornerRadius: CGFloat = MovaVisualStyle.cardRadius,
        elevated: Bool = false,
        surfaceOpacity: Double = 1
    ) {
        self.tint = tint
        self.cornerRadius = cornerRadius
        self.elevated = elevated
        self.surfaceOpacity = surfaceOpacity
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if NeoDesign.enabled {
            // One flat fill, no rim, gradient or shadow: the cheapest thing to composite in a long scroll.
            shape.fill(NeoHue.closest(to: tint).pale).opacity(surfaceOpacity)
        } else {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            // Liquid Glass era: every card/panel is a NEUTRAL `.regular` glass surface — the health
            // colour lives in the content (numbers, glyphs, arcs), not the surface itself. A caller's
            // `tint` survives only as a faint domain rim so a tinted card still reads its family at a
            // glance; the Card-transparency setting keeps fading the whole surface exactly as before.
            shape
                .fill(.clear)
                .glassEffect(.regular, in: shape)
                .overlay {
                    if let tint {
                        shape.strokeBorder(tint.opacity(0.22), lineWidth: 0.8)
                    }
                }
                .opacity(surfaceOpacity)
        } else {
            // Scrolling stacks contain many panels. Layered translucent gradients and blurred shadows
            // multiply their compositing work, so iOS uses one theme-aware fill and a thin tinted rim.
            // This changes decorative depth only; card geometry and the design-system colors stay the same.
            shape
                .fill(MovaVisualStyle.surface)
                .overlay(shape.strokeBorder(
                    tint?.opacity(0.14) ?? MovaVisualStyle.borderHighlight.opacity(elevated ? 0.9 : 0.65),
                    lineWidth: 0.8
                ))
                .opacity(surfaceOpacity)
        }
        #else
        shape
            .fill(
                LinearGradient(
                    colors: [MovaVisualStyle.surfaceTop, MovaVisualStyle.surfaceBottom],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay {
                if let tint {
                    shape.fill(
                        LinearGradient(
                            colors: [tint.opacity(0.055), tint.opacity(0.012), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            }
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [MovaVisualStyle.borderHighlight.opacity(0.72), MovaVisualStyle.border.opacity(0.52)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.8
                )
            )
            .shadow(
                color: scheme == .dark ? .black.opacity(elevated ? 0.34 : 0.18) : .black.opacity(0.10),
                radius: elevated ? 18 : 9,
                x: 0,
                y: elevated ? 10 : 5
            )
            .opacity(surfaceOpacity)
        #endif
        }
    }
}

/// Shared edge-to-edge chrome for sheet and split-view headers. Unlike a card it has no
/// rounded outline or elevation, but it uses the same top-lit surface ramp and divider token.
public struct MovaChromeSurface: View {
    public init() {}

    public var body: some View {
        if NeoDesign.enabled {
            MovaVisualStyle.canvas
        } else {
            #if os(iOS)
            if #available(iOS 26.0, *) {
                // Liquid Glass era: sheet/split chrome is a full-bleed glass panel so the page beneath
                // refracts through the header strip, keeping the bottom divider hairline.
                Color.clear
                    .glassEffect(.regular, in: .rect)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(MovaVisualStyle.divider)
                            .frame(height: 0.5)
                    }
            } else {
                legacy
            }
            #else
            legacy
            #endif
        }
    }

    private var legacy: some View {
        LinearGradient(
            colors: [MovaVisualStyle.surfaceTop, MovaVisualStyle.surfaceBottom],
            startPoint: .top,
            endPoint: .bottom
        )
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(MovaVisualStyle.divider)
                .frame(height: 0.5)
        }
    }
}

public extension View {
    func movaPanel(
        tint: Color? = nil,
        cornerRadius: CGFloat = MovaVisualStyle.cardRadius,
        elevated: Bool = false,
        surfaceOpacity: Double = 1
    ) -> some View {
        background {
            MovaPanelSurface(
                tint: tint,
                cornerRadius: cornerRadius,
                elevated: elevated,
                surfaceOpacity: surfaceOpacity
            )
        }
    }
}
