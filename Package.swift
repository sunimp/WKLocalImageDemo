// swift-tools-version: 6.1

import PackageDescription

let swiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
]

let package = Package(
    name: "WKLocalAssetKit",
    platforms: [
        .iOS(.v17),
    ],
    products: [
        // 聚合伞模块：外部项目只需依赖此产品即可使用全部三种本地资源桥接方案。
        .library(name: "WKLocalAssetKit", targets: ["WKLocalAssetKit"]),
        // 按需单模块引入：
        .library(name: "WKLocalAssetCore", targets: ["WKLocalAssetCore"]),
        .library(name: "WKSchemeAssetHandler", targets: ["WKSchemeAssetHandler"]),
        .library(name: "WKJSBridgeAssetChannel", targets: ["WKJSBridgeAssetChannel"]),
        .library(name: "WKLoopbackAssetServer", targets: ["WKLoopbackAssetServer"]),
    ],
    targets: [
        .target(
            name: "WKLocalAssetCore",
            swiftSettings: swiftSettings
        ),
        .target(
            name: "WKSchemeAssetHandler",
            dependencies: ["WKLocalAssetCore"],
            swiftSettings: swiftSettings
        ),
        .target(
            name: "WKJSBridgeAssetChannel",
            dependencies: ["WKLocalAssetCore"],
            swiftSettings: swiftSettings
        ),
        .target(
            name: "WKLoopbackAssetServer",
            dependencies: ["WKLocalAssetCore"],
            swiftSettings: swiftSettings
        ),
        .target(
            name: "WKLocalAssetKit",
            dependencies: [
                "WKLocalAssetCore",
                "WKSchemeAssetHandler",
                "WKJSBridgeAssetChannel",
                "WKLoopbackAssetServer",
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "WKLocalAssetKitTests",
            dependencies: [
                "WKLocalAssetCore",
                "WKSchemeAssetHandler",
                "WKJSBridgeAssetChannel",
                "WKLoopbackAssetServer",
            ],
            swiftSettings: swiftSettings
        ),
    ]
)
