// swift-tools-version:5.9
import PackageDescription

// LiftingOracle — the spec-042 parity oracle generator.
//
// Prints the canonical `key=result` lines for `LiftingImporter.parse(data:)` over a
// fixed fixture set — Strong CSV (bare + unit-bearing weight headers), FitNotes CSV
// (kg + lbs columns) and a malformed-rows spread — plus the `detectFormat` verdicts.
// The stdout is pasted verbatim as the expected literal in
// `android/app/src/test/java/com/mova/ingest/LiftingSwiftOracleTest.kt` — regenerate
// with `swift run`, never edit the Kotlin literal to make it pass. The mirror literals
// live in `Packages/StrandImport/Tests/StrandImportTests/LiftingImporterTests.swift`.
let package = Package(
    name: "lifting-oracle",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(path: "../../Packages/StrandImport"),
    ],
    targets: [
        .executableTarget(name: "lifting-oracle",
                          dependencies: ["StrandImport"]),
    ]
)
