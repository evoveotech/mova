import SwiftUI
import StrandDesign
#if canImport(UIKit)
import UIKit
#endif

/// Standard scrollable screen container: title + dark surface + content column.
struct ScreenScaffold<Content: View, Trailing: View>: View {
    /// Optional — when nil (and no subtitle) the header is omitted entirely, so a screen can supply its
    /// own custom header in `content` (iOS Today's compact top bar).
    let title: LocalizedStringKey?
    var subtitle: LocalizedStringKey? = nil
    /// Optional pull-to-refresh hook. When set, the scroll view becomes `.refreshable`
    /// (the standard iPhone gesture for a data dashboard). Defaults to nil so callers that
    /// don't opt in are unaffected — and on macOS `.refreshable` surfaces no affordance.
    var onRefresh: (() async -> Void)? = nil
    /// Lazily materialise the content column. When `true` the inner stack is a `LazyVStack`,
    /// so a screen whose content ends in a long `ForEach` only builds the cards on screen
    /// rather than all of them up-front — the fix for Intelligence "ALL" freezing on an
    /// 800+ day imported history (#345). Defaults to `false` so every existing caller keeps
    /// the eager `VStack` and its identical layout/scroll behaviour.
    var lazy: Bool = false
    /// Optional full-bleed view drawn behind the scroll content at the TOP of the screen (e.g. Today's
    /// day-cycle scene). Defaults to nil so other screens stay on the flat canvas; nil renders nothing.
    var topBackground: AnyView? = nil
    /// Optional element pinned to the header's trailing edge (e.g. the strap-battery badge on Today).
    /// Defaults to `EmptyView` via the convenience init below, so other screens are unaffected.
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content

    // iPad runs the shared screens full-screen, where an uncapped column gives 120+ character lines
    // in landscape. On iOS regular width (iPad) the readable column is capped + centred; compact
    // (iPhone) and macOS are unchanged. macOS also reports a horizontalSizeClass, so the cap is gated
    // by `#if os(iOS)` — a runtime size-class check alone would also narrow the Mac detail pane.
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var hSizeClass
    /// #1532 recurrence fix: the real viewport width, measured by a background GeometryReader.
    /// Used to hard-cap the scroll content column so no child can widen the ScrollView's reported
    /// content size and enable horizontal panning. `.scrollBounceBehavior(.basedOnSize)` alone
    /// (the only part of #1532 that landed) only suppresses bounce when content does NOT
    /// overflow — but a child that briefly asks for more width than the screen (a long unwrapped
    /// URL, a code block, a measured-width control that hasn't settled) makes the content genuinely
    /// overflow and enables real horizontal panning. This cap makes that structurally impossible.
    /// iOS-only; macOS is unchanged. Zero until the first layout pass, so the initial frame uses
    /// `.infinity` (no cap) — the cap locks in on the very next redraw.
    @State private var viewportWidth: CGFloat = 0
    #endif

    /// Bumped (via the environment) when the iOS tab shell wants THIS screen scrolled to the top — an
    /// at-root re-tap of the active tab (#198 follow-up). Default 0 never changes, so macOS and every
    /// non-tab screen keep their exact prior scroll behaviour.
    @Environment(\.scrollToTopSignal) private var scrollToTopSignal

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            // Scroll-to-top anchor (#198 follow-up): a zero-height marker pinned above the content so an
            // at-root tab re-tap can bring the screen back to the very top. Layout-neutral.
            Color.clear.frame(height: 0).id(screenScaffoldTopAnchorID)
            column
            #if os(iOS)
            // Unified side margins matching the floating navigation bar so every page's cards + header line up
            // to the same edges (2026-07-02); macOS keeps the classic 28 in the #else branch.
            .padding(.horizontal, MovaMetrics.screenHPadding)
            .padding(.top, 24)
            // The tab bar floats over the scroll content, so the last card sat hidden behind it.
            // Reserve extra bottom scroll room so every screen's final card clears the floating bar.
            .padding(.bottom, MovaMetrics.tabBarClearance)
            // iPad: cap the readable column, then centre it in the full-width scroll viewport.
            // iPhone (.compact): the inner frame is .infinity/.leading, identical to before.
            .frame(maxWidth: hSizeClass == .regular ? 700 : .infinity,
                   alignment: hSizeClass == .regular ? .center : .leading)
            .frame(maxWidth: .infinity, alignment: .center)
            // #1532 recurrence fix: hard-cap the entire scroll content to the measured viewport
            // width so no child can ever widen the ScrollView's reported content size and enable
            // horizontal panning. This is the cap that was withdrawn from the #1532 merge.
            // iOS-only (the GeometryReader measuring viewportWidth is also iOS-only); macOS is
            // unchanged. `.frame(width:)` sets the reported content width without clipping — children
            // that need more wrap/truncate per SwiftUI's normal layout. Zero on the first frame
            // (before the background GeometryReader fires), so fall back to `.infinity` (no cap).
            .frame(width: viewportWidth > 0 ? viewportWidth : .infinity)
            #else
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
            #endif
        }
        #if os(iOS)
        // #697: stop a vertical scroll from drifting/bouncing the screen left-right. `.basedOnSize` only
        // permits horizontal bounce when content genuinely overflows the width (it does not here, the column
        // is width-capped), so the spurious horizontal rubber-band that caused the sideways drift is gone.
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        // iOS 26: progressive soft edge so scrolled rows fade under the status bar / tab bar instead
        // of colliding with chrome text; no-op on older iOS.
        .movaSoftScrollEdgeEffect()
        // #1532 recurrence fix: measure the viewport width via a background GeometryReader so we
        // can hard-cap the scroll content above. Background so it doesn't affect layout; iOS-only.
        .background {
            GeometryReader { g in
                Color.clear
                    .onAppear { viewportWidth = g.size.width }
                    .onChange(of: g.size.width) { _, newWidth in viewportWidth = newWidth }
            }
        }
        #endif
        // The flat canvas, plus an optional full-bleed TOP backdrop (Today's day-cycle scene) drawn behind
        // the scroll content — edge-to-edge under the status bar. The scene is CONFINED to the header+hero
        // band (see SceneScreenBackground.height) so it fades out ABOVE the dashboard cards, which then sit
        // on the opaque canvas and stay fully legible (2026-06-23: cards were "losing the data").
        .background(alignment: .top) {
            ZStack(alignment: .top) {
                StrandPalette.surfaceBase
                topBackground
            }
            .ignoresSafeArea()
        }
        .modifier(RefreshableIfNeeded(onRefresh: onRefresh))
        #if os(macOS)
        // The mac window toolbar's default vibrant material washed the top of the liquid day-of-sky WHITE
        // (the scroll-under-titlebar blend). Hide it so the sky reads edge-to-edge and dark, like iOS.
        .toolbarBackground(.hidden, for: .windowToolbar)
        #endif
        #if os(iOS)
        // Scroll-to-top on an at-root tab re-tap (#198 follow-up). iOS-only: the tab shell is the only
        // driver, and gating here keeps the two-param onChange off macOS 13. Inert until the signal moves.
        .onChange(of: scrollToTopSignal) { _, _ in
            withAnimation(.easeOut(duration: 0.35)) { proxy.scrollTo(screenScaffoldTopAnchorID, anchor: .top) }
        }
        // A screen that brings its own header keeps the system bar, so it keeps a way back.
        .neoPage(drawsHeader: title != nil)
        #endif
        }
    }

    /// The header + content column. `lazy` swaps the eager `VStack` for a `LazyVStack` so a long
    /// trailing `ForEach` (Intelligence "ALL") builds cards on demand instead of all at once. The
    /// alignment/spacing/header are identical in both branches, so the non-lazy path is byte-for-byte
    /// the previous layout. `@ViewBuilder` lets the two stack types resolve to one opaque return.
    @ViewBuilder private var column: some View {
        if lazy {
            LazyVStack(alignment: .leading, spacing: 20) {
                if title != nil || subtitle != nil { header }
                content()
            }
        } else {
            VStack(alignment: .leading, spacing: 20) {
                if title != nil || subtitle != nil { header }
                content()
            }
        }
    }

    #if os(iOS)
    private var neoHeader: some View {
        NeoPageHeader(title: title, subtitle: subtitle, trailing: trailing)
    }
    #endif

    @ViewBuilder private var header: some View {
        #if os(iOS)
        if NeoDesign.enabled { neoHeader } else { classicHeader }
        #else
        classicHeader
        #endif
    }

    private var classicHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let title {
                    // Match the liquid home's title face (SF Rounded 28) so every page's header reads
                    // identically (2026-07-02 cohesion pass).
                    Text(title)
                        .font(StrandFont.rounded(28))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                }
                if let subtitle {
                    Text(subtitle).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                }
            }
            Spacer(minLength: 0)
            trailing()
        }
    }
}

extension ScreenScaffold where Trailing == EmptyView {
    /// Convenience init for the common case with no header trailing element — keeps every existing
    /// call site (which never passed `trailing`) source-compatible.
    init(title: LocalizedStringKey?, subtitle: LocalizedStringKey? = nil,
         onRefresh: (() async -> Void)? = nil, lazy: Bool = false, topBackground: AnyView? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, subtitle: subtitle, onRefresh: onRefresh, lazy: lazy,
                  topBackground: topBackground, trailing: { EmptyView() }, content: content)
    }
}

/// Applies `.refreshable` only when a refresh hook is provided. A ViewModifier (rather than an
/// inline `if`) keeps the two branches the same opaque type, and means nil callers — every macOS
/// screen — never attach the modifier at all.
private struct RefreshableIfNeeded: ViewModifier {
    let onRefresh: (() async -> Void)?
    func body(content: Content) -> some View {
        if let onRefresh {
            content.refreshable { await onRefresh() }
        } else {
            content
        }
    }
}

/// Empty / pending-data placeholder for screens still gathering history. Mirrors `DataPendingNote`'s
/// icon-anchored card so an empty screen reads as an intentional state rather than a stray text box.
struct ComingSoon: View {
    let what: LocalizedStringKey
    var symbol: String = "sparkles"
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            #if os(iOS)
            if NeoDesign.enabled {
            NeoEmptyMark()
            } else {
            Image(systemName: symbol)
                .font(StrandFont.headline)
                .foregroundStyle(StrandPalette.accent)
                .accessibilityHidden(true)
            }
            #else
            Image(systemName: symbol)
                .font(StrandFont.headline)
                .foregroundStyle(StrandPalette.accent)
                .accessibilityHidden(true)
            #endif
            VStack(alignment: .leading, spacing: 8) {
                Text("Coming together")
                    .font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                Text(what)
                    .font(StrandFont.body).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .modifier(ComingSoonSurface())
    }
}

/// Neo surfaces empty-state copy in a warm-tinted block; classic keeps the frosted card.
private struct ComingSoonSurface: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        if NeoDesign.enabled {
            content.neoBlock(.warm)
        } else {
            content.padding(20).frame(maxWidth: .infinity, alignment: .leading).frostedCardSurface()
        }
        #else
        content.padding(20).frame(maxWidth: .infinity, alignment: .leading).frostedCardSurface()
        #endif
    }
}

/// A reusable "what shows now vs what needs an import" note. Bold title line plus a
/// body line, with an info/sparkles SF Symbol. Used for empty/pending data states so
/// every screen explains the live-now path and the import path with timing.
/// Pulsing "history sync in progress" line (#77). Shown above a screen's empty state while the
/// strap's historical offload runs, so a half-loaded screen ("No nights here yet") reads as
/// in-progress rather than final. Shows the honest live signal — chunks pulled so far — never a
/// percent (total pending is unknowable from the protocol, so a determinate bar would lie).
struct SyncingHistoryNote: View {
    let chunks: Int

    var body: some View {
        HStack(spacing: 10) {
            StatePill("Syncing strap history…", tone: .accent, pulsing: true)
            if chunks > 0 {
                Text("\(chunks) chunks pulled")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
        }
    }
}

/// Coarse relative-time label for the "History synced N ago" sync-status line. Pure — `now` is
/// injectable so the bucket edges are unit-testable (RelativeAgoTests) — and deliberately the same
/// buckets as the Android `relativeAgo` (LiveScreen.kt, ed6a31d) so the two apps read identically.
/// Clamps future timestamps (strap-clock skew) to "just now", never negative.
func relativeAgo(_ epochSeconds: TimeInterval,
                 now: TimeInterval = Date().timeIntervalSince1970) -> String {
    let d = max(0, Int(now - epochSeconds))
    switch d {
    case ..<60:     return String(localized: "just now")
    case ..<3600:   return String(localized: "\(d / 60) min ago")
    case ..<86_400: return String(localized: "\(d / 3600) h ago")
    default:        return String(localized: "\(d / 86_400) d ago")
    }
}

/// The small × a dismissible info-card carries in-flow at the trailing edge of its top row — centred
/// on the header line rather than overlaid in the card's top-right corner (where it collided with
/// trailing content like the CALIBRATING tier chip). Shared by `DataPendingNote` and Today's callouts
/// so every card's dismiss affordance sits in the same place; the caller owns what dismiss means
/// (Today routes it into the Updates inbox so the card stays restorable).
struct CardDismissButton: View {
    let action: () -> Void
    var body: some View {
        Button { withAnimation(StrandMotion.interactive) { action() } } label: {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(StrandPalette.textTertiary)
                .padding(8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dismiss to Updates")
    }
}

struct DataPendingNote: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    var symbol: String = "sparkles"
    /// Optional in-flow × at the title row's trailing edge. nil renders the original title+body note.
    var onDismiss: (() -> Void)? = nil

    var body: some View {
        #if os(iOS)
        if NeoDesign.enabled {
        HStack(alignment: .top, spacing: MovaMetrics.space3) {
            NeoSpot(symbol, hue: .charge, size: 40)
            VStack(alignment: .leading, spacing: MovaMetrics.space1) {
                Text(title).font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                Text(message).font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .neoBlock(.charge)
        .accessibilityElement(children: .combine)
        } else {
        StrandCard(padding: 20) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(message)
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let onDismiss {
                    Spacer(minLength: 4)
                    CardDismissButton(action: onDismiss)
                }
            }
        }
        }
        #else
        StrandCard(padding: 20) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(message)
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let onDismiss {
                    Spacer(minLength: 4)
                    CardDismissButton(action: onDismiss)
                }
            }
        }
        #endif
    }
}

#if os(iOS)
// MARK: - The iPhone page header

/// A page's title row. On a page someone opened from another one, the round back button leads it.
struct NeoPageHeader<Trailing: View>: View {
    let title: LocalizedStringKey?
    var subtitle: LocalizedStringKey? = nil
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.neoShowsBack) private var showsBack
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            HStack(alignment: .center, spacing: MovaMetrics.space3) {
                if showsBack { NeoIconButton(symbol: "chevron.left", label: "Back") { dismiss() } }
                if let title {
                    Text(title).font(showsBack ? NeoStyle.headline : NeoStyle.screenTitle)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 0)
                trailing()
            }
            .frame(minHeight: NeoStyle.minHitTarget)
            if let subtitle {
                Text(subtitle).font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, showsBack ? -MovaMetrics.space3 : 0)
    }
}

private struct NeoShowsBackKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True when the page's own header has to offer the way back.
    var neoShowsBack: Bool {
        get { self[NeoShowsBackKey.self] }
        set { self[NeoShowsBackKey.self] = newValue }
    }
}

extension View {
    /// Swaps the system bar for the page's own header on pages pushed onto a stack. The first page of a
    /// sheet, and any pushed page with bar buttons of its own, keep the system bar.
    func neoPage(drawsHeader: Bool = true) -> some View { modifier(NeoPageChrome(drawsHeader: drawsHeader)) }
}

private struct NeoPageChrome: ViewModifier {
    let drawsHeader: Bool
    @Environment(\.isPresented) private var isPresented
    /// Nil until the page is on its stack; until then a presented page is taken to be a pushed one.
    @State private var ownsHeader: Bool?

    func body(content: Content) -> some View {
        let own = drawsHeader && (ownsHeader ?? isPresented)
        content
            .environment(\.neoShowsBack, own)
            .toolbar(own ? .hidden : .automatic, for: .navigationBar)
            .background(NeoStackReader { ownsHeader = $0 }.frame(width: 0, height: 0))
    }
}

/// Reports whether the page it sits in was pushed onto a navigation stack and has no bar buttons to lose.
private struct NeoStackReader: UIViewControllerRepresentable {
    let found: (Bool) -> Void

    func makeUIViewController(context: Context) -> Reader { Reader(found) }
    func updateUIViewController(_ reader: Reader, context: Context) {}

    final class Reader: UIViewController {
        private let found: (Bool) -> Void
        private var last: Bool?

        init(_ found: @escaping (Bool) -> Void) {
            self.found = found
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a storyboard") }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            report()
        }

        // Bar buttons can arrive after the page is on its stack, so look again once it has settled.
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            report()
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent != nil { report() }
        }

        private func report() {
            var page: UIViewController? = self
            while let next = page?.parent, !(next is UINavigationController) { page = next }
            guard let page, let nav = page.parent as? UINavigationController else { return send(false) }
            // With the bar hidden the system stops the swipe from the left edge; this turns it back on.
            nav.interactivePopGestureRecognizer?.delegate = NeoSwipeBack.shared
            let item = page.navigationItem
            let hasButtons = !(item.rightBarButtonItems ?? []).isEmpty || !(item.leftBarButtonItems ?? []).isEmpty
            send(nav.viewControllers.first !== page && !hasButtons)
        }

        private func send(_ value: Bool) {
            guard value != last else { return }
            last = value
            DispatchQueue.main.async { [found] in found(value) }
        }
    }
}

/// Lets the edge swipe go back whenever there is a page to go back to, and never on a stack's first page,
/// where letting it start would freeze the stack.
private final class NeoSwipeBack: NSObject, UIGestureRecognizerDelegate {
    static let shared = NeoSwipeBack()

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let nav = gesture.view?.next as? UINavigationController else { return false }
        return nav.viewControllers.count > 1 && nav.transitionCoordinator == nil
    }
}
#endif

// MARK: - Scroll-to-top signal (#198 follow-up)

/// An incrementing token the iOS tab shell bumps when the user re-taps the ALREADY-at-root active tab,
/// to scroll that tab's root screen to the top (the other half of the iOS tab convention #197/#198 left
/// unserved — an at-root re-tap is otherwise a no-op). `ScreenScaffold` and `LiquidTodayView` observe it
/// and scroll to their top anchor when it changes. Default 0 is never bumped outside the tab shell, so
/// macOS (sidebar, no tab re-tap) and every non-tab screen are completely unaffected.
/// Zero-height scroll-to-top target id. File scope, not a `static` on `ScreenScaffold` — the latter is
/// generic (`<Content, Trailing>`) and Swift forbids stored static properties on generic types.
private let screenScaffoldTopAnchorID = "screenScaffold.top"

private struct ScrollToTopSignalKey: EnvironmentKey {
    static let defaultValue: Int = 0
}

extension EnvironmentValues {
    var scrollToTopSignal: Int {
        get { self[ScrollToTopSignalKey.self] }
        set { self[ScrollToTopSignalKey.self] = newValue }
    }
}
