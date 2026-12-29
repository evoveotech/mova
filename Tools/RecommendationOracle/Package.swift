// swift-tools-version:5.9
import PackageDescription

// RecommendationOracle — the spec-029 parity oracle generator.
//
// Prints the canonical `name=result` lines for `DailyRecommendations.evaluate`
// over a fixed case spread. The stdout is pasted verbatim as the expected
// literal in `android/app/src/test/java/com/mova/analytics/recommendation/
// DailyRecommendationsSwiftOracleTest.kt` — regenerate with `swift run`, never
// edit the Kotlin literal to make it pass.
let package = Package(
    name: "recommendation-oracle",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(path: "../../Packages/StrandAnalytics"),
        .package(path: "../../Packages/WhoopStore"),
    ],
    targets: [
        .executableTarget(name: "recommendation-oracle",
                          dependencies: ["StrandAnalytics", "WhoopStore"]),
    ]
)
