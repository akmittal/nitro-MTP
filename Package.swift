// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "NitroMTPWorkspace",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "NitroMTP", targets: ["NitroMTP"])
    ],
    dependencies: [
        .package(path: "Packages/NitroMTPCore")
    ],
    targets: [
        .executableTarget(
            name: "NitroMTP",
            dependencies: [
                .product(name: "NitroMTPCore", package: "NitroMTPCore")
            ],
            path: "NitroMTP",
            exclude: [
                "Info.plist",
                "NitroMTP.entitlements"
            ],
            resources: [
                .copy("Assets")
            ]
        )
    ]
)
