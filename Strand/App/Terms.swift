import Foundation

/// The Terms of Use the first-run gate presents. Bump `currentVersion` when the terms MATERIALLY
/// change (risk / liability / medical / affiliation wording) to re-prompt every user for a fresh
/// acknowledgment; leave it for typo fixes. Mirrored on Android by `MovaPrefs.TERMS_VERSION`. The
/// full text lives in this file — the `points` list below is the agreement shown in-app.
enum Terms {
    static let currentVersion = "2.1"

    /// The Privacy Policy version the hosted-sync sign-up attests to
    /// (`acceptedPrivacyVersion` on `POST /auth/register`). Bump when the
    /// policy materially changes. Mirrored on Android by `MovaPrefs`/Terms.
    static let privacyVersion = "1.0"

    /// The load-bearing points the user must accept on first launch — the plain-English summary of
    /// The §1–§6 points below. Kept identical to the Android `Terms.points`. Each is (headline, body).
    /// Wrapped in `String(localized:)` (the `RhythmView.points` pattern) so the gate is localized
    /// like the rest of the app (PR #984); the English wording is the key, and the binding text
    /// stays this file's English text — a translation here is a courtesy, not the agreement.
    static let points: [(String, String)] = [
        (String(localized: "Independent: not affiliated with any device maker"),
         String(localized: "MOVA is an unofficial project: not affiliated with, endorsed by, or sponsored by WHOOP, Inc., Oura, Polar, Xiaomi, or any other device maker. Their trademarks are used only to name the hardware MOVA works with.")),
        (String(localized: "Using MOVA may breach your device maker's Terms of Service"),
         String(localized: "Use it only with a device you own, to read your own data. Whether to use it (and any effect on your device-maker account, subscription, the device itself, or its warranty) is your decision, and your risk alone.")),
        (String(localized: "Independent build: at your own risk"),
         String(localized: "MOVA talks to your strap's firmware over an unofficial, independently-mapped protocol. There is a residual risk to the device, its data, and its connection to official services. You assume that risk.")),
        (String(localized: "Not a medical device, not medical advice"),
         String(localized: "Every metric is an unvalidated approximation. Don't use MOVA to diagnose, treat, or make any health decision. Always consult a qualified professional.")),
        (String(localized: "No warranty; liability limited"),
         String(localized: "MOVA is free and provided \"as is\", with no warranty. Liability is limited to the maximum extent the law that applies to you allows, and nothing here removes protections your local law won't let us remove.")),
    ]

    /// The affirmative attestations the user must EACH tick before Accept enables (clickwrap). Two
    /// consolidated consents — one covering the user's relationship to device makers (affiliation +
    /// ownership + use-at-own-risk), one covering what MOVA is and the liability waiver — so each
    /// tick is a distinct, knowing acknowledgment of a different subject rather than one blanket box.
    /// Mirrors the Android `Terms.attestations`. The English wording is the binding key (like
    /// `points`); the English text here is the agreement.
    /// NOTE: the exact legal phrasing here should be reviewed by a solicitor before this ships publicly.
    static let attestations: [String] = [
        String(localized: "I am not an employee, contractor, or affiliate of WHOOP or of any other device maker MOVA works with, and I am not using MOVA on their behalf. I own each device I will use with MOVA and will only use it to access my own data. Doing so is my decision and my risk, including any effect on my device-maker account, subscription, device, or warranty, and it may breach that maker's Terms of Service."),
        String(localized: "I understand MOVA is unofficial, is provided free and \"as is\" with no warranty, and is not a medical device or medical advice. To the fullest extent the law allows, I will not hold the MOVA project or its contributors liable for any loss or damage arising from my use of it."),
    ]
}
