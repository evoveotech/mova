// swift-tools-version:5.9
import PackageDescription

// FormulaOracle — the spec-041 parity oracle generator.
//
// Prints the canonical `key=result` lines for `FormulaRescorePolicy.isRescoreOwed` swept over
// the full input space (absent / low / equal / high / sentinel stamps), plus the two shared
// literals. The stdout is pasted verbatim as the expected literal in
// `android/app/src/test/java/com/mova/analytics/FormulaRescorePolicyTest.kt` — regenerate
// with `swift run`, never edit the Kotlin literal to make it pass. The mirror literals live in
// `Packages/StrandAnalytics/Tests/StrandAnalyticsTests/FormulaRescorePolicyTests.swift`.
let package = Package(
    name: "formula-oracle",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(path: "../../Packages/StrandAnalytics"),
    ],
    targets: [
        .executableTarget(name: "formula-oracle",
                          dependencies: ["StrandAnalytics"]),
    ]
)
