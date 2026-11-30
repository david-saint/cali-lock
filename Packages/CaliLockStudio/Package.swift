// swift-tools-version: 6.0

import PackageDescription

/// Studio Black design system for CaliLock's watchOS and iOS surfaces: colour tokens, the three type voices,
/// the motion family, the edge clock, timing strip, studio light and the CALI mascot renders.
///
/// SwiftUI-only (no UIKit/AppKit views). It builds for macOS too, so screens can be rendered and tested there.
let package = Package(
    name: "CaliLockStudio",
    platforms: [
        .iOS(.v18),
        .watchOS(.v11),
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "CaliLockStudio",
            targets: ["CaliLockStudio"]
        )
    ],
    targets: [
        .target(
            name: "CaliLockStudio",
            resources: [
                .copy("Resources/Cali")
            ]
        ),
        .testTarget(
            name: "CaliLockStudioTests",
            dependencies: ["CaliLockStudio"]
        )
    ]
)
