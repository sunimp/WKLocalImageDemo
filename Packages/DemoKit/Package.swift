// swift-tools-version: 6.1

import PackageDescription

let swiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
]

let package = Package(
    name: "DemoKit",
    platforms: [
        .iOS(.v17),
    ],
    products: [
        .library(name: "DemoKit", targets: ["DemoKit"]),
    ],
    dependencies: [
        .package(path: "../.."),
    ],
    targets: [
        .target(
            name: "DemoKit",
            dependencies: [
                .product(name: "WKLocalAssetKit", package: "WKLocalImageDemo"),
            ],
            swiftSettings: swiftSettings
        ),
    ]
)
