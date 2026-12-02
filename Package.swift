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
        // 聚合伞模块：外部项目只需依赖此产品即可让真实 HTTPS WKWebView 安全 fetch 本地资源。
        .library(name: "WKLocalAssetKit", targets: ["WKLocalAssetKit"]),
        // 按需单模块引入：
        .library(name: "WKLocalAssetCore", targets: ["WKLocalAssetCore"]),
        .library(name: "WKLoopbackAssetServer", targets: ["WKLoopbackAssetServer"]),
    ],
    targets: [
        .target(
            name: "WKLocalAssetCore",
            swiftSettings: swiftSettings
        ),
        .target(
            name: "WKLoopbackAssetServer",
            dependencies: ["WKLocalAssetCore"],
            resources: [
                .process("Resources"),
            ],
            swiftSettings: swiftSettings
        ),
        .target(
            name: "WKLocalAssetKit",
            dependencies: [
                "WKLocalAssetCore",
                "WKLoopbackAssetServer",
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "WKLocalAssetKitTests",
            dependencies: [
                "WKLocalAssetCore",
                "WKLoopbackAssetServer",
            ],
            swiftSettings: swiftSettings
        ),
    ]
)
