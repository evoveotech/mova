import Foundation

/// Single source of truth for project identity and attribution. Deliberately
/// contains no author/AI identifiers so the public repo can stay anonymous.
enum ProjectInfo {
    static let appName = "MOVA"
    static let tagline = "Any strap. Your data. Our cloud — or fully offline. Your choice."
    static let version = "0.1.0"
    /// Public contact for questions, feedback, bug reports. Baked into every platform.
    static let contactEmail = "support@evoveo.tech"

    /// Engineering credit shown in Settings.
    static let attributions: [(repo: String, note: String)] = [
        ("Evoveo Tech", "MOVA platform"),
    ]
}
