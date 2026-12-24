import SwiftUI

/// Whether the wearer runs the character-led "Neo" iPhone interface or the classic shared
/// screens. Ported from the noop iPhone redesign (ryanbr/noop#3005): upstream rewrote the
/// iOS path of every shared screen in place; MOVA keeps BOTH paths and lets the wearer pick
/// in Settings → Appearance → App design.
///
/// The gate is iOS-only: every `Neo`-prefixed page and every redesigned code path is compiled
/// `#if os(iOS)`, so macOS always takes the classic branch and this flag can only ever be
/// true on iPhone/iPad. Default ON — the new design is what new installs see, and opting back
/// to Classic is the escape hatch the setting exists for.
public enum NeoDesign {
    /// `UserDefaults`/`@AppStorage` key. Bool. The default is true: `object(forKey:)` returns
    /// nil for a fresh install, and nil must read as "new design".
    public static let storageKey = "mova.neoDesign"

    /// The live read for code paths that are not SwiftUI views (palette/metrics helpers that
    /// cannot hold an `@AppStorage`). Views that need to re-render on a flip read the same key
    /// through `@AppStorage` so the change invalidates them.
    public static var enabled: Bool {
        #if os(iOS)
        UserDefaults.standard.object(forKey: storageKey) as? Bool ?? true
        #else
        false
        #endif
    }
}
