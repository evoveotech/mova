// swift-tools-version:5.9
import PackageDescription

// QuickLogOracle — the spec-043 parity oracle generator.
//
// Runs `QuickLogParser.parse` over the fixed corpus below (every grammar branch + edge cases)
// and prints `line|atMinutes|intent` — one canonical line per corpus entry. The stdout is
// pasted verbatim as the expected literal in
// `android/app/src/test/java/com/mova/analytics/QuickLogParserTest.kt` — regenerate with
// `swift run`, never edit the Kotlin literal to make it pass. The mirror literals live in
// `Packages/StrandAnalytics/Tests/StrandAnalyticsTests/QuickLogParserTests.swift`.
let package = Package(
    name: "quicklog-oracle",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(path: "../../Packages/StrandAnalytics"),
    ],
    targets: [
        .executableTarget(name: "quicklog-oracle",
                          dependencies: ["StrandAnalytics"]),
    ]
)
