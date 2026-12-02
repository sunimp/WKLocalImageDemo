# WKLocalImageDemo / WKLocalAssetKit

[![iOS](https://img.shields.io/badge/iOS-17.0%2B-blue.svg)](#)
[![Swift](https://img.shields.io/badge/Swift-6.0-orange.svg)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

面向 iOS 17+ 的 **真实远端 HTTPS WKWebView 安全 `fetch()` 本地 Bundle / 沙盒资源** 可复用 SwiftPM 核心库（`WKLocalAssetKit`）与远程 HTTPS React 演示工程。

- **独立远端 HTTPS H5 仓库**：[sunimp/WKLocalImageDemo-Web](https://github.com/sunimp/WKLocalImageDemo-Web)（部署于 GitHub Pages：`https://sunimp.github.io/WKLocalImageDemo-Web/`）
- **为什么选择本机 Loopback HTTP Server（`127.0.0.1`）而不是 `WKURLSchemeHandler`？**
  - 当业务要求保留真实的 `https://` Origin（不隔离该域名的 Cookie / LocalStorage / 第三方登录态）时，WebKit 会将自定义 scheme（`app-local://`）视作非 Secure Scheme，从而以 **Active Mixed Content** 拦截 `fetch('app-local://...')`（且 Apple 无公开 API 放行）。
  - 而 W3C Secure Contexts 与 WebKit 明确将 **`127.0.0.1` 归为 Potentially Trustworthy Origin**，完全豁免 HTTPS Mixed Content 拦截，100% 公开 API、App Store 审核安全、零 Base64 膨胀。

## 核心库能力（SwiftPM 直接复用）

根目录 [Package.swift](Package.swift) 采用 Swift 6 严格并发模式、零第三方依赖，可被外部项目直接通过 GitHub URL 引入（不包含任何 Demo UI 或前端资源）：

- **`WKLocalAssetCore`**
  - `SafePathResolver`：防 `../`、`%2e%2e`、空字节与符号链接越权路径解析
  - `MIMETypeResolver`：基于 `UniformTypeIdentifiers` (`UTType`) 的 MIME 识别
  - `CORSPolicy`：精确 Origin 白名单、`OPTIONS` Preflight 204 与 Exposed Headers 生成
  - `ByteRangeSpec`：HTTP `Range: bytes=start-end` 解析
  - `MediaAndTransformService`：ImageIO 下采样缩略图、CoreImage 实时二维码 PNG、WAV 音频合成、ETag 计算
  - `LocalImageRepository`：Bundle / Sandbox Documents / Sandbox Caches 统一仓储
- **`WKLoopbackAssetServer`**
  - `LoopbackHTTPServer`：基于 Apple `Network.framework` (`NWListener`) + `OSAllocatedUnfairLock`，仅绑 `127.0.0.1:<随机端口>`，支持 `GET/POST Body/HEAD/OPTIONS`
  - `LocalAssetHTTPServer`：内置 CORS、一次性 Token 鉴权（`Authorization: Bearer` 或 `?token=`）、ImageIO `?w=<px>` 按需下采样、`ETag / 304`、`Range / 206`、健康检查 `/health`，以及 `WKLoopbackRoutePlugin` 自定义路由扩展点
- **`WKLocalAssetKit`**
  - 聚合伞模块，一行 `import WKLocalAssetKit` 导出全部核心能力

### SwiftPM 接入示例

```swift
dependencies: [
    .package(url: "https://github.com/sunimp/WKLocalImageDemo.git", branch: "main"),
]
```

```swift
import WKLocalAssetKit

let repo = LocalImageRepository.makeDefault()
let cors = CORSPolicy(allowedOrigins: ["https://sunimp.github.io"])
let server = LocalAssetHTTPServer(repository: repo, corsPolicy: cors)
let port = try await server.start()
// 通过 WKUserScript 将 "http://127.0.0.1:\(port)" 和 server.authToken 注入到 HTTPS 页面即可
```

> 宿主 App 需在 `Info.plist` 中配置 `NSAppTransportSecurity` → `NSAllowsLocalNetworking = YES` 以允许访问 `127.0.0.1`。

## 仓库目录结构

```text
WKLocalImageDemo/
├── Package.swift                  # 可复用的核心库 SwiftPM 清单（外部项目直接依赖）
├── Sources/                       # 核心库源码（零 Demo 依赖）
│   ├── WKLocalAssetCore/
│   ├── WKLoopbackAssetServer/
│   └── WKLocalAssetKit/
├── Tests/WKLocalAssetKitTests/    # Swift Testing 核心库与 Loopback 集成单元测试
├── Packages/DemoKit/              # 独立 Demo 模块（SwiftUI 容器 + Demo 扩展路由）
├── App/                           # 薄宿主壳 + 预置素材（无内置前端）
├── project.yml                    # XcodeGen 工程配置
└── WKLocalImageDemo.xcodeproj     # Xcode 直接打开即运行
```

## License

[MIT](LICENSE) © 2026 Sun
