# WKLocalImageDemo / WKLocalAssetKit

[![iOS](https://img.shields.io/badge/iOS-17.0%2B-blue.svg)](#)
[![Swift](https://img.shields.io/badge/Swift-6.0-orange.svg)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

面向 iOS 17+ 的 **WKWebView × H5 (`fetch`) 读取 App 本地 Bundle / 沙盒资源** 可复用 SwiftPM 工具库（`WKLocalAssetKit`）与交互式 React 对比 Demo。

核心库与 Demo 代码彻底解耦：外部项目可直接通过 Swift Package Manager 引入根目录的 `WKLocalAssetKit`（或按需只引入单个子模块），不携带任何 Demo UI 或前端资源。

## 为什么做这个项目？

在 WKWebView 中，远端或独立源的 H5 页面使用 `fetch()` 读取 App 本地 Bundle / 沙盒图片时，会遇到 **CORS 跨源限制、OPTIONS Preflight 预检、`WKURLSchemeTask` 取消崩溃、路径穿越安全风险、Base64 体积膨胀、Loopback 后台断连** 等典型工程坑。

本仓完整实现并同屏对比了三种主流方案：

| 方案 | 模块 | 协议 / 通道 | CORS / Preflight | 传输开销 | 适用场景 |
| --- | --- | --- | --- | --- | --- |
| **1. `WKURLSchemeHandler`（推荐）** | `WKSchemeAssetHandler` | `app-local://<scope>/<path>` | 需回 `HTTPURLResponse` + CORS + `OPTIONS 204` | **0%（二进制直出）** | 90% 场景：多图/大图、下采样、`Range 206`、离线 API |
| **2. `WKScriptMessageHandlerWithReply`** | `WKJSBridgeAssetChannel` | `webkit.messageHandlers` | 无 CORS 限制（IPC） | **+33%（Base64 膨胀）** | 偶发读小图、不改 WebView scheme 配置 |
| **3. Loopback HTTP Server** | `WKLoopbackAssetServer` | `http://127.0.0.1:<port>` | 跨端口 CORS + `OPTIONS 204` + Token 鉴权 | **0%（标准 HTTP）** | 大音视频流、跨框架复用标准 HTTP 协议 |

## 核心库模块（SwiftPM 可直接复用）

根目录 [Package.swift](Package.swift) 采用 Swift 6 严格并发模式，零第三方依赖，全面使用 `@Observable`、Swift Concurrency、`OSAllocatedUnfairLock`、`ContinuousClock`、`UTType` 与现代 `URL` 路径 API：

- **`WKLocalAssetCore`**：安全路径解析（防 `../` / `%2e%2e` / 符号链接越权）、`UTType` MIME 解析、`CORSPolicy`、HTTP `ByteRangeSpec` 解析、ImageIO 下采样、CoreImage 二维码生成、ETag 计算、Bundle/Documents/Caches 仓储。
- **`WKSchemeAssetHandler`**：生产级 `WKURLSchemeHandler`，内置 CORS、OPTIONS 预检、ImageIO `?w=<px>` 按需缩略图、`ETag / 304`、`Range / 206`、`webView(_:stop:)` 状态机取消保护，以及 `WKSchemeRoutePlugin` 自定义路由扩展点。
- **`WKJSBridgeAssetChannel`**：基于 `WKScriptMessageHandlerWithReply` 的异步图片通道，支持自定义动作扩展。
- **`WKLoopbackAssetServer`**：基于 Apple `Network.framework` (`NWListener`) 的纯 `127.0.0.1` HTTP 服务（含 Token 鉴权图片服务与静态 Web 托管服务）。
- **`WKLocalAssetKit`**：聚合伞模块，一行 `import WKLocalAssetKit` 引入全部能力。

### SwiftPM 接入示例

```swift
dependencies: [
    .package(url: "https://github.com/sunimp/WKLocalImageDemo.git", branch: "main"),
]
```

在 Target 中引入 `WKLocalAssetKit`（或按需引入 `WKSchemeAssetHandler` 等子产品）：

```swift
import WebKit
import WKLocalAssetKit

let repo = LocalImageRepository.makeDefault()
let cors = CORSPolicy(allowedOrigins: ["https://your-h5.example.com"])
let schemeHandler = LocalImageSchemeHandler(
    scheme: "app-local",
    repository: repo,
    corsPolicy: cors
)

let config = WKWebViewConfiguration()
config.setURLSchemeHandler(schemeHandler, forURLScheme: "app-local")
```

扩展自定义路由（如离线 API / 动态资源）只需实现 `WKSchemeRoutePlugin` 并传入 `plugins:`，参考 [DemoSchemeRoutes.swift](Packages/DemoKit/Sources/DemoKit/DemoSchemeRoutes.swift)。

## 仓库目录结构

```text
WKLocalImageDemo/
├── Package.swift                  # 可复用的核心库 SwiftPM 清单（外部项目直接依赖）
├── Sources/                       # 核心库源码（零 Demo 依赖）
│   ├── WKLocalAssetCore/
│   ├── WKSchemeAssetHandler/
│   ├── WKJSBridgeAssetChannel/
│   ├── WKLoopbackAssetServer/
│   └── WKLocalAssetKit/
├── Tests/WKLocalAssetKitTests/    # Swift Testing 核心库单元测试
├── Packages/DemoKit/              # 独立 Demo 模块（UI + Demo 扩展路由）
├── App/                           # 极薄 iOS 宿主壳 + 预置素材 + WebDist 产物
├── Web/                           # React 18 + Vite + TypeScript H5 源码
├── scripts/build-web.sh           # 重建前端并同步到 App/Resources/WebDist
├── project.yml                    # XcodeGen 工程配置
└── WKLocalImageDemo.xcodeproj     # Xcode 直接打开即运行
```

## 运行 Demo

1. 用 Xcode 打开 `WKLocalImageDemo.xcodeproj`，选择任意 iOS 17.0+ 模拟器或真机按 `Cmd + R`。
2. 界面上半区（蓝框）为 **Native SwiftUI 本地图片库**（支持 Bundle / Documents / Caches 筛选与实时写入动态沙盒 PNG）；下半区（紫框 + 地址栏）为 **WKWebView React H5**，内含三个板块：
   - **三方案对比**：同屏并发对比耗时、传输体积（含 JSBridge `+33%` 膨胀）与单方案链路详情。
   - **Scheme 能力**：演示 ImageIO 按需缩略图、CoreImage 实时二维码、`Range 206` 分片音频播放、离线 `GET/POST` JSON API、`ETag 304` 缓存、`AbortController` + `stop:` 取消防崩溃。
   - **CORS & 抓包**：开关 `OPTIONS` Preflight、切换 Loopback Token（含故意传错 Token 测 `401`）、一键测试 `../` 路径穿越 `403` 拦截及完整响应头查看。

### 修改 React 前端或工程配置

```bash
# 修改 Web/ 源码后重新构建到 App/Resources/WebDist
./scripts/build-web.sh

# 修改 project.yml 后重新生成 Xcode 工程
xcodegen generate
```

## License

[MIT](LICENSE) © 2026 Sun
