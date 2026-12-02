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
        // 聚合伞模块：外部项目直接依赖此产品即可使用 WKURLSchemeHandler 本地资源方案。
        .library(name: "WKLocalAssetKit", targets: ["WKLocalAssetKit"]),
        // 按需单模块引入：
        .library(name: "WKLocalAssetCore", targets: ["WKLocalAssetCore"]),
        .library(name: "WKSchemeAssetHandler", targets: ["WKSchemeAssetHandler"]),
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
            name: "WKLocalAssetKit",
            dependencies: [
                "WKLocalAssetCore",
                "WKSchemeAssetHandler",
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "WKLocalAssetKitTests",
            dependencies: [
                "WKLocalAssetCore",
                "WKSchemeAssetHandler",
            ],
            swiftSettings: swiftSettings
        ),
    ]
)
