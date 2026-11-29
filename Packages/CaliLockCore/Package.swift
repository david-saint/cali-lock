// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "CaliLockCore",
    platforms: [
        .macOS(.v15),
        .iOS(.v18),
        .watchOS(.v11)
    ],
    products: [
        .library(
            name: "CaliLockCore",
            targets: ["CaliLockCore"]
        )
    ],
    targets: [
        .target(
            name: "CaliLockCore",
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "CaliLockCoreTests",
            dependencies: ["CaliLockCore"]
        )
    ]
)
