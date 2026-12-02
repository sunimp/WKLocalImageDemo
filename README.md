# WKLocalImageDemo / WKLocalAssetKit

[![iOS](https://img.shields.io/badge/iOS-17.0%2B-blue.svg)](#)
[![Swift](https://img.shields.io/badge/Swift-6.0-orange.svg)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

面向 iOS 17+ 的 **`WKURLSchemeHandler` 本地资源桥接**可复用 SwiftPM 核心库（`WKLocalAssetKit`）与远程 HTTPS React H5 演示工程。

- **独立远端 HTTPS H5 仓库**：[sunimp/WKLocalImageDemo-Web](https://github.com/sunimp/WKLocalImageDemo-Web)（部署于 GitHub Pages：`https://sunimp.github.io/WKLocalImageDemo-Web/`）
- **专注唯一推荐方案**：仅保留 `WKURLSchemeHandler`，完整演示 **远端 HTTPS 页面 → 自定义协议 `app-local://`** 的真实跨源 `fetch()`、CORS 白名单校验、`OPTIONS` Preflight 与 6 大生产级进阶能力。

## 核心库能力（SwiftPM 直接复用）

根目录 [Package.swift](Package.swift) 采用 Swift 6 严格并发模式、零第三方依赖，可被外部项目直接通过 GitHub URL 引入（不包含任何 Demo UI 或前端资源）：

- **`WKLocalAssetCore`**
  - `SafePathResolver`：防 `../`、`%2e%2e`、空字节与符号链接越权路径解析
  - `MIMETypeResolver`：基于 `UniformTypeIdentifiers` (`UTType`) 的 MIME 识别
  - `CORSPolicy`：精确 Origin 白名单、`OPTIONS` Preflight 204 与 Exposed Headers 生成
  - `ByteRangeSpec`：HTTP `Range: bytes=start-end` 解析
  - `MediaAndTransformService`：ImageIO 下采样缩略图、CoreImage 实时二维码 PNG、WAV 音频合成、ETag 计算
  - `LocalImageRepository`：Bundle / Sandbox Documents / Sandbox Caches 统一仓储
- **`WKSchemeAssetHandler`**
  - `LocalImageSchemeHandler`：内置本地图片安全读取、ImageIO `?w=<px>` 按需缩略图、`ETag / 304`、`Range / 206`、`activeTasks` 生命周期防 `webView(_:stop:)` 崩溃，以及 `WKSchemeRoutePlugin` 自定义路由扩展点
- **`WKLocalAssetKit`**
  - 聚合伞模块，一行 `import WKLocalAssetKit` 导出全部核心能力

### SwiftPM 接入示例

```swift
dependencies: [
    .package(url: "https://github.com/sunimp/WKLocalImageDemo.git", branch: "main"),
]
```

```swift
import WebKit
import WKLocalAssetKit

let repo = LocalImageRepository.makeDefault()
let cors = CORSPolicy(allowedOrigins: ["https://sunimp.github.io"])
let schemeHandler = LocalImageSchemeHandler(
    scheme: "app-local",
    repository: repo,
    corsPolicy: cors
)

let config = WKWebViewConfiguration()
config.setURLSchemeHandler(schemeHandler, forURLScheme: "app-local")
```

按需扩展自定义路由（如离线 JSON API、动态二维码、流式媒体）只需实现 `WKSchemeRoutePlugin`，参考 [DemoSchemeRoutes.swift](Packages/DemoKit/Sources/DemoKit/DemoSchemeRoutes.swift)。

## 仓库目录结构

```text
WKLocalImageDemo/
├── Package.swift                  # 可复用的核心库 SwiftPM 清单（外部项目直接依赖）
├── Sources/                       # 核心库源码（零 Demo 依赖）
│   ├── WKLocalAssetCore/
│   ├── WKSchemeAssetHandler/
│   └── WKLocalAssetKit/
├── Tests/WKLocalAssetKitTests/    # Swift Testing 核心库单元测试
├── Packages/DemoKit/              # 独立 Demo 模块（SwiftUI 容器 + Demo 扩展路由）
├── App/                           # 薄宿主壳 + 预置素材（无内置前端）
├── project.yml                    # XcodeGen 工程配置
└── WKLocalImageDemo.xcodeproj     # Xcode 直接打开即运行
```

## 运行 Demo

1. 用 Xcode 打开 `WKLocalImageDemo.xcodeproj`，选择任意 iOS 17.0+ 模拟器或真机按 `Cmd + R`。
2. 上半区（蓝框）为 **Native SwiftUI 本地图片库**（Bundle / Documents / Caches 筛选 + 动态写入沙盒 PNG）；下半区（紫框 + 地址栏）为加载远端 HTTPS 页面 `https://sunimp.github.io/WKLocalImageDemo-Web/` 的 **WKWebView**。

## License

[MIT](LICENSE) © 2026 Sun
