// swift-tools-version:5.9
import PackageDescription

// Opt into targeted strict-concurrency checking so data-race safety is
// compiler-enforced rather than maintained by hand.
let strictConcurrency: [SwiftSetting] = [
    .enableExperimentalFeature("StrictConcurrency=targeted"),
]

let package = Package(
    name: "StrandDesign",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [.library(name: "StrandDesign", targets: ["StrandDesign"])],
    dependencies: [],
    targets: [
        .target(name: "StrandDesign", swiftSettings: strictConcurrency),
        .testTarget(name: "StrandDesignTests", dependencies: ["StrandDesign"]),
    ]
)
