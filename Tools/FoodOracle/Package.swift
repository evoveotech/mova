// swift-tools-version:5.9
import PackageDescription

// FoodOracle — the spec-032 parity oracle generator.
//
// Prints the canonical `name=result` lines for the food-log pure twins
// (`LogicalDay.date`/`key`/`days`/`moment`, `DayKeyNumbers.of`,
// `FoodLog.MealKind.around`, `FoodLog.meals`, `FoodLog.FoodTotals.sum`,
// `FoodLog.quickEntry`/`edited`) over a fixed fixture spread, including a
// DST window. The stdout is pasted verbatim as the expected literal in
// `android/app/src/test/java/com/mova/analytics/FoodSwiftOracleTest.kt`
// — regenerate with `swift run`, never edit the Kotlin literal to make it pass.
let package = Package(
    name: "food-oracle",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(path: "../../Packages/StrandAnalytics"),
        .package(path: "../../Packages/WhoopStore"),
    ],
    targets: [
        .executableTarget(name: "food-oracle",
                          dependencies: ["StrandAnalytics", "WhoopStore"]),
    ]
)
