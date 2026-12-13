// swift-tools-version: 6.2
// 6.2 is deliberate: it is the oldest manifest every host in the portfolio resolves, and a
// manifest newer than a host's toolchain cannot be resolved there (see SwiftPush's Package.swift).
import PackageDescription

// SQLite.
//
// On Apple platforms the SDK ships a universal libsqlite3 and the code imports the `SQLite3`
// module directly. Naming pkg-config or a Homebrew provider there is worse than naming nothing
// (Homebrew's copy is arm64-only and breaks the x86_64 half of a universal build), so
// `CSwiftSQLite` is only linked on Linux, where the toolchain ships no SQLite module.
//
// The target is `CSwiftSQLite`, not `CSQLite`: a `CSQLite` system-library target already exists
// in swift-oauth and clashes in any package graph that holds both.
#if os(Linux)
let sqlite: Target = .systemLibrary(
    name: "CSwiftSQLite",
    pkgConfig: "sqlite3",
    providers: [.apt(["libsqlite3-dev"])]
)
#else
let sqlite: Target = .systemLibrary(name: "CSwiftSQLite")
#endif

let package = Package(
    name: "SwiftSQLite",
    platforms: [.macOS(.v14), .iOS(.v17), .watchOS(.v10), .tvOS(.v17), .visionOS(.v1)],
    products: [
        .library(name: "SwiftSQLite", targets: ["SwiftSQLite"]),
        // Test support for packages built on SwiftSQLite: add it to test targets only.
        .library(name: "SwiftSQLiteTesting", targets: ["SwiftSQLiteTesting"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-docc-plugin", from: "1.3.0"),
    ],
    targets: [
        sqlite,
        .target(
            name: "SwiftSQLite",
            dependencies: [.target(name: "CSwiftSQLite", condition: .when(platforms: [.linux, .android]))],
            resources: [.copy("SwiftSQLite.docc")],
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
        .target(
            name: "SwiftSQLiteTesting",
            dependencies: ["SwiftSQLite"],
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
        .testTarget(
            name: "SwiftSQLiteTests",
            dependencies: [
                "SwiftSQLite", "SwiftSQLiteTesting",
                // The tests read files through the raw C API as an independent check on what the package reports.
                .target(name: "CSwiftSQLite", condition: .when(platforms: [.linux, .android])),
            ],
            // The 0.2.1 fixture databases are read through #filePath, not bundled, so SwiftPM must not warn that they are unhandled.
            exclude: ["Fixtures"],
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
    ]
)
