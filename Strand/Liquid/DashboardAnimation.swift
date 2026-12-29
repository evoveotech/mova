import SwiftUI

/// Whether the dashboard tab this subtree sits in is the one on screen. The tab shell sets it
/// per-tab (`selectedTab == N`) so a 60 Hz frame clock (the living score rings, the liquid vessels)
/// stands down while its tab is hidden rather than ticking for a picture nobody can see.
private struct DashboardActiveKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    var dashboardIsActive: Bool {
        get { self[DashboardActiveKey.self] }
        set { self[DashboardActiveKey.self] = newValue }
    }
}

/// Reports whether an animated dashboard element is actually on screen — mounted AND, where the OS
/// reports it, not scrolled out — so its frame clock only runs while the pixels are being drawn.
private struct DashboardAnimationVisibility: ViewModifier {
    @Binding var visible: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18, macOS 15, *) {
            content
                .onAppear { visible = true }
                .onDisappear { visible = false }
                .onScrollVisibilityChange(threshold: 0.01) { value in
                    Task { @MainActor in if visible != value { visible = value } }
                }
        } else {
            content.onAppear { visible = true }.onDisappear { visible = false }
        }
    }
}
extension View {
    func dashboardAnimationVisibility(_ visible: Binding<Bool>) -> some View {
        modifier(DashboardAnimationVisibility(visible: visible))
    }
}
