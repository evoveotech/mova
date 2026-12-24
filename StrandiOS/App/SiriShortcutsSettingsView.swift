#if os(iOS)
import SwiftUI

/// Tells the wearer about the App Intents `MOVAShortcuts` registers with Siri, Spotlight and Shortcuts
/// (see StrandiOS/System/MOVAAppIntents.swift), and opens the Shortcuts app. The layout is `SiriPage`.
struct SiriShortcutsSettingsView: View {
    var body: some View { SiriPage() }
}
#endif
