// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "NitroMTPCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "NitroMTPCore",
            targets: ["NitroMTPCore"]
        )
    ],
    targets: [
        .target(
            name: "NitroMTPCore",
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        ),
        .testTarget(
            name: "NitroMTPCoreTests",
            dependencies: ["NitroMTPCore"]
        )
    ]
)
