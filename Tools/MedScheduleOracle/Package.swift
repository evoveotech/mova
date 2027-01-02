// swift-tools-version:5.9
import PackageDescription

// MedScheduleOracle — the spec-044 parity oracle generator.
//
// Runs `MedicationSchedule.planOccurrences` over the fixed fixture matrix below (times ×
// weekday masks × `from` instants — including a DST-adjacent boundary and month/year edges)
// and prints `label|from|zone|occurrences=csv` — one canonical line per fixture. The stdout
// is pasted verbatim as the expected literal in
// `android/app/src/test/java/com/mova/analytics/MedicationScheduleTest.kt` — regenerate with
// `swift run`, never edit the Kotlin literal to make it pass. The mirror literals live in
// `Packages/StrandAnalytics/Tests/StrandAnalyticsTests/MedicationScheduleTests.swift`.
let package = Package(
    name: "med-schedule-oracle",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(path: "../../Packages/StrandAnalytics"),
    ],
    targets: [
        .executableTarget(name: "med-schedule-oracle",
                          dependencies: ["StrandAnalytics"]),
    ]
)
