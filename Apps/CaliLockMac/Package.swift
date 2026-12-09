// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "CaliLockMac",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "CaliLockMacKit",
            targets: ["CaliLockMacKit"]
        ),
        .executable(
            name: "CaliLockMac",
            targets: ["CaliLockMac"]
        )
    ],
    dependencies: [
        .package(name: "CaliLockCore", path: "../../Packages/CaliLockCore")
    ],
    targets: [
        .target(
            name: "CaliLockMacKit",
            dependencies: [
                .product(name: "CaliLockCore", package: "CaliLockCore")
            ],
            path: ".",
            exclude: [
                "App",
                "Branding",
                "Tests",
                "Scripts",
                "build",
                "Info.plist",
                "CaliLockMac.entitlements",
                "CaliLockMac-CloudKit.entitlements"
            ],
            sources: [
                "Audio",
                "Locking",
                "Persistence",
                "Shared",
                "Telemetry",
                "UI",
                "Vision"
            ],
            resources: [
                .copy("Resources")
            ]
        ),
        .executableTarget(
            name: "CaliLockMac",
            dependencies: [
                "CaliLockMacKit",
                .product(name: "CaliLockCore", package: "CaliLockCore")
            ],
            path: "App"
        ),
        .testTarget(
            name: "CaliLockMacTests",
            dependencies: [
                "CaliLockMacKit",
                .product(name: "CaliLockCore", package: "CaliLockCore")
            ],
            path: "Tests/CaliLockMacTests"
        )
    ]
)
