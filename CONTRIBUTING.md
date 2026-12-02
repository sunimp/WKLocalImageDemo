# Contributing

欢迎提交 Issue 或 Pull Request 完善 `WKLocalAssetKit` 核心能力或补充 WKWebView 本地资源桥接场景。

## 本地开发

- 核心库位于根目录 `Sources/` 与 `Tests/`，修改后请确保 `xcodebuild test` 全量通过。
- Demo 专属逻辑请放在 `Packages/DemoKit/` 或 `Web/`，避免污染可复用核心库。
- 修改 `Web/` 后请运行 `./scripts/build-web.sh` 同步构建产物。
