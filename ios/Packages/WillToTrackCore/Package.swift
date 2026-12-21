// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "WillToTrackCore",
    // macOS is listed only so `swift test` runs in the terminal; the app targets are iOS/watchOS.
    platforms: [.iOS(.v26), .watchOS(.v26), .macOS(.v15)],
    products: [
        .library(name: "WillToTrackModels", targets: ["WillToTrackModels"]),
        .library(name: "WillToTrackAlgorithms", targets: ["WillToTrackAlgorithms"]),
        .library(name: "WillToTrackStorage", targets: ["WillToTrackStorage"]),
    ],
    dependencies: [
        // The ONLY third-party dependency (docs/DECISIONS.md). Used by WillToTrackStorage alone.
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.0"),
    ],
    targets: [
        .target(name: "WillToTrackModels"),
        // Pure Swift: no dependencies, no HealthKit / SwiftUI / database imports.
        .target(name: "WillToTrackAlgorithms"),
        .target(
            name: "WillToTrackStorage",
            // Algorithms: PRs and trophies are recomputed inside the same write as the set change.
            dependencies: ["WillToTrackModels", "WillToTrackAlgorithms", .product(name: "GRDB", package: "GRDB.swift")]
        ),
        .testTarget(name: "WillToTrackAlgorithmsTests", dependencies: ["WillToTrackAlgorithms"]),
        .testTarget(
            name: "WillToTrackStorageTests",
            dependencies: ["WillToTrackStorage", "WillToTrackModels"]
        ),
    ]
)
