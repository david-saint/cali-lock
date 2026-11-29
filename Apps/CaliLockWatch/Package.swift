// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "CaliLockWatch",
    platforms: [
        .watchOS(.v11),
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "CaliLockWatchKit",
            targets: ["CaliLockWatchKit"]
        )
    ],
    dependencies: [
        .package(name: "CaliLockCore", path: "../../Packages/CaliLockCore")
    ],
    targets: [
        .target(
            name: "CaliLockWatchKit",
            dependencies: [
                .product(name: "CaliLockCore", package: "CaliLockCore")
            ],
            path: ".",
            exclude: [
                "App",
                "Tests",
                "Scripts",
                "Info.plist",
                "CaliLockWatch.entitlements",
                "project.yml",
                "CaliLockWatch.xcodeproj"
            ],
            sources: [
                "Shared",
                "Workout",
                "Telemetry",
                "UI"
            ]
        ),
        .testTarget(
            name: "CaliLockWatchTests",
            dependencies: [
                "CaliLockWatchKit",
                .product(name: "CaliLockCore", package: "CaliLockCore")
            ],
            path: "Tests/CaliLockWatchTests"
        )
    ]
)
