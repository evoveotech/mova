import Foundation
import UIKit

/// What a strap double-tap (or a wrist-off trigger) does on iOS.
enum iOSActionKind: String, Codable, CaseIterable, Identifiable {
    case none
    case buzzBack
    case markMoment
    case runShortcut

    var id: String { rawValue }
    var label: String {
        switch self {
        case .none:        return "Nothing"
        case .buzzBack:    return "Buzz back (confirm)"
        case .markMoment:  return "Mark a moment"
        case .runShortcut: return "Run a Shortcut…"
        }
    }
    var symbol: String {
        switch self {
        case .none:        return "circle.slash"
        case .buzzBack:    return "waveform.path"
        case .markMoment:  return "mappin.and.ellipse"
        case .runShortcut: return "bolt.fill"
        }
    }
}

/// iOS-side side effects.
enum iOSActions {
    /// Run an iOS Shortcut by name via the `shortcuts://` URL scheme.
    static func runShortcut(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "shortcuts://run-shortcut?name=\(encoded)") else { return }
        UIApplication.shared.open(url)
    }

    /// Copy text to the iOS pasteboard.
    static func copyToPasteboard(_ text: String) {
        UIPasteboard.general.string = text
    }
}
