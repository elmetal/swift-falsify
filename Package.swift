// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "swift-falsify",
    platforms: [
        .macOS(.v15),
        .iOS(.v18),
        .tvOS(.v18),
        .watchOS(.v11),
        .visionOS(.v2),
    ],
    products: [
        .library(
            name: "Falsify",
            targets: ["Falsify"]
        )
    ],
    targets: [
        .target(
            name: "Falsify",
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency")
            ],
        ),
        .testTarget(
            name: "FalsifyTests",
            dependencies: ["Falsify"],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency")
            ],
        ),
    ]
)
