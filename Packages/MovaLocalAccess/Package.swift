// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MovaLocalAccess",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "MovaLocalAccessCore", targets: ["MovaLocalAccessCore"]),
        .executable(name: "mova-local-access", targets: ["mova-local-access"]),
    ],
    dependencies: [
        // Supply-chain: pinned EXACT (not `from:`) so a clean resolve can't auto-pull a newer —
        // potentially compromised — upstream release. Must match the same exact version in the
        // other Packages/*/Package.swift and project.yml, or SPM resolution fails. Bump deliberately.
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "6.29.3"),
    ],
    targets: [
        .target(
            name: "MovaLocalAccessCore",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
        .executableTarget(
            name: "mova-local-access",
            dependencies: ["MovaLocalAccessCore"]
        ),
        .testTarget(
            name: "MovaLocalAccessCoreTests",
            dependencies: [
                "MovaLocalAccessCore",
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
    ]
)
