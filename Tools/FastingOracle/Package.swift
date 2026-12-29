// swift-tools-version:5.9
import PackageDescription

// FastingOracle — the spec-033 parity oracle generator.
//
// Prints the canonical `name=result` lines for the fasting-timer pure twins
// (`FastingTimer.status`/`durationText`/`line`/`endedRange`/`newFast`/
// `stopping`/`notingMeal`/`asksToEnd`/`answering`) over a fixed fixture
// spread. The stdout is pasted verbatim as the expected literal in
// `android/app/src/test/java/com/mova/analytics/FastingSwiftOracleTest.kt`
// — regenerate with `swift run`, never edit the Kotlin literal to make it
// pass. Every input is an epoch integer, so the output is
// machine-independent.
let package = Package(
    name: "fasting-oracle",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(path: "../../Packages/StrandAnalytics"),
        .package(path: "../../Packages/WhoopStore"),
    ],
    targets: [
        .executableTarget(name: "fasting-oracle",
                          dependencies: ["StrandAnalytics", "WhoopStore"]),
    ]
)
