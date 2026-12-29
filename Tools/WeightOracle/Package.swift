// swift-tools-version:5.9
import PackageDescription

// WeightOracle — the spec-031 parity oracle generator.
//
// Prints the canonical `name=result` lines for the weight-series pure twins
// (`WeightSeries.merge`/`mergeEntries`/`displayWeight`/`currentWeight`,
// `WeightTrendSummary.summarize`/`smoothedSeries`,
// `GoalMeasure.smoothedSeries`, `GoalMilestones.observedRatePerDay`) over a
// fixed fixture spread. The stdout is pasted verbatim as the expected literal
// in `android/app/src/test/java/com/mova/analytics/WeightSeriesSwiftOracleTest.kt`
// — regenerate with `swift run`, never edit the Kotlin literal to make it pass.
let package = Package(
    name: "weight-oracle",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(path: "../../Packages/StrandAnalytics"),
        .package(path: "../../Packages/WhoopStore"),
    ],
    targets: [
        .executableTarget(name: "weight-oracle",
                          dependencies: ["StrandAnalytics", "WhoopStore"]),
    ]
)
