import SwiftUI

// MARK: - Native Liquid Glass search field
//
// Shared search chrome for every in-app filter/search bar. iOS 26 uses the platform
// `glassEffect` capsule; macOS and older iOS keep a solid elevated pill (not a
// hand-rolled blur stack). Liquid Glass is intentionally iOS-only — macOS stays on
// the standard surface. Clear control, magnifying-glass glyph, and accessibility
// wiring stay identical across call sites.

/// Full-width rounded search field with native Liquid Glass on iOS 26+.
public struct MovaLiquidGlassSearchField: View {
    @Binding private var text: String
    private let prompt: String
    private let accessibilityPrompt: String
    private var externalFocus: FocusState<Bool>.Binding?
    @FocusState private var internalFocus: Bool

    public init(text: Binding<String>,
                prompt: String,
                accessibilityLabel: String? = nil,
                isFocused: FocusState<Bool>.Binding? = nil) {
        self._text = text
        self.prompt = prompt
        self.accessibilityPrompt = accessibilityLabel ?? prompt
        self.externalFocus = isFocused
    }

    public var body: some View {
        HStack(spacing: MovaMetrics.space2) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(StrandPalette.textSecondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(StrandFont.body)
                .foregroundStyle(StrandPalette.textPrimary)
                .focused(focusBinding)
                .submitLabel(.search)
                #if os(iOS)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                #endif
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(StrandPalette.textTertiary)
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear search"))
            }
        }
        .padding(.horizontal, MovaMetrics.space4)
        .padding(.vertical, MovaMetrics.space3)
        .nativeLiquidGlassSearchChrome()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(accessibilityPrompt))
    }

    private var focusBinding: FocusState<Bool>.Binding {
        externalFocus ?? $internalFocus
    }
}

#if os(iOS)
/// Neutral `.regular` glass variant builder (iOS 26+): optional tone tint + interactive touch
/// response. Kept OUT of @ViewBuilder scope — `if let` inside a result-builder function is parsed as
/// a builder branch, so mutating the glass there fails to type-check. Callers availability-gate.
@available(iOS 26.0, *)
private func movaGlassVariant(tint: Color?, tintOpacity: Double, interactive: Bool) -> Glass {
    var glass = Glass.regular
    if let tint { glass = glass.tint(tint.opacity(tintOpacity)) }
    if interactive { glass = glass.interactive() }
    return glass
}
#endif

public extension View {
    /// Capsule Liquid Glass search chrome. iOS 26 uses interactive `glassEffect`; macOS and older
    /// iOS use the shared elevated pill surface. Glass APIs stay behind `#if os(iOS)` so macOS
    /// (deployment 13) never type-checks or applies Liquid Glass.
    @ViewBuilder
    func nativeLiquidGlassSearchChrome() -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            self.movaStandardSearchChrome()
        }
        #else
        self.movaStandardSearchChrome()
        #endif
    }

    /// Circular / capsule interactive Liquid Glass button chrome (Home header, live-workout controls,
    /// workout-selection close/chips). iOS 26 only; every other platform keeps the caller's
    /// `fallback` (standard material / press style) unchanged.
    @ViewBuilder
    func nativeLiquidGlassButtonChrome<Fallback: View>(
        controlSize: ControlSize = .small,
        capsule: Bool = false,
        @ViewBuilder fallback: () -> Fallback
    ) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            self
                .buttonStyle(.glass)
                .buttonBorderShape(capsule ? .capsule : .circle)
                .controlSize(controlSize)
        } else {
            fallback()
        }
        #else
        fallback()
        #endif
    }

    /// Interactive circular `glassEffect` finish layer (e.g. Home profile photo over glass).
    /// No-op outside iOS 26 so macOS never imports the glass path.
    @ViewBuilder
    func nativeLiquidGlassCircleFinish() -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: Circle())
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Capsule `glassEffect` finish for pills / badges / chips. iOS 26 renders a capsule of glass —
    /// `tint` hues the material so a tone-carrying chip keeps its colour identity (accent data, not a
    /// flat fill); `interactive` adds the touch-reactive variant for tappable chips. Every other
    /// platform (and older iOS) applies `fallback()` as the capsule background unchanged.
    @ViewBuilder
    func movaGlassCapsuleChrome<Fallback: View>(
        tint: Color? = nil,
        interactive: Bool = false,
        @ViewBuilder fallback: () -> Fallback
    ) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            self.glassEffect(movaGlassVariant(tint: tint, tintOpacity: 0.35, interactive: interactive),
                             in: Capsule(style: .continuous))
        } else {
            self.background { fallback() }
        }
        #else
        self.background { fallback() }
        #endif
    }

    /// Soft scroll-edge effect on iOS 26 — content fading under transparent chrome (status bar, tab
    /// bar) gets the system's progressive blur instead of text colliding with the clock. No-op else.
    @ViewBuilder
    func movaSoftScrollEdgeEffect() -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: .all)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Circular `glassEffect` disc for header icon buttons (Today top bar, disc buttons over the
    /// scenic band). iOS 26 renders interactive glass; elsewhere `fallback()` supplies the flat disc.
    @ViewBuilder
    func movaGlassIconDisc<Fallback: View>(
        tint: Color? = nil,
        @ViewBuilder fallback: () -> Fallback
    ) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            self.glassEffect(movaGlassVariant(tint: tint, tintOpacity: 0.4, interactive: true),
                             in: Circle())
        } else {
            self.background { fallback() }
        }
        #else
        self.background { fallback() }
        #endif
    }

    @ViewBuilder
    private func movaStandardSearchChrome() -> some View {
        self.background(
            MovaPanelSurface(cornerRadius: MovaVisualStyle.pillRadius, elevated: false)
        )
    }
}
