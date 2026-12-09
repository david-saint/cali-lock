// swift-tools-version: 6.0

import PackageDescription

/// CaliLockiOSKit: the testable core of the iPhone app (session flow, Screen Time scheduling, unlock sync,
/// pose pipeline and the Studio Black screens). The Xcode project in `project.yml` compiles the same folders
/// into the app target; this manifest exists so the logic runs under `swift test` on macOS.
///
/// FamilyControls, ManagedSettings, DeviceActivity, CloudKit push and the camera are iOS-only and sit behind
/// `#if os(iOS)` / `canImport` guards, so the package also builds for macOS.
let package = Package(
    name: "CaliLockiOS",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "CaliLockiOSKit",
            targets: ["CaliLockiOSKit"]
        )
    ],
    dependencies: [
        .package(name: "CaliLockCore", path: "../../Packages/CaliLockCore"),
        .package(name: "CaliLockStudio", path: "../../Packages/CaliLockStudio")
    ],
    targets: [
        .target(
            name: "CaliLockiOSKit",
            dependencies: [
                .product(name: "CaliLockCore", package: "CaliLockCore"),
                .product(name: "CaliLockStudio", package: "CaliLockStudio")
            ],
            path: ".",
            exclude: [
                "App",
                "Extensions",
                "Tests",
                "Scripts",
                "Resources",
                "Info.plist",
                "CaliLockiOS.entitlements",
                "project.yml",
                "CaliLockiOS.xcodeproj"
            ],
            sources: [
                "Shared",
                "Audio",
                "Session",
                "ScreenTime",
                "Sync",
                "Vision",
                "UI"
            ]
        ),
        .testTarget(
            name: "CaliLockiOSTests",
            dependencies: [
                "CaliLockiOSKit",
                .product(name: "CaliLockCore", package: "CaliLockCore")
            ],
            path: "Tests/CaliLockiOSTests"
        )
    ]
)
