//
//  WKJSBridgeAssetChannel.swift
//  WKJSBridgeAssetChannel
//
//  Created by Sun on 2026/12/2.
//

import Foundation
import WebKit
import WKLocalAssetCore

/// 可复用的 `WKScriptMessageHandlerWithReply` 本地图片通道。
///
/// 内置通用动作：
/// - `getRuntimeConfig`：返回宿主注入的运行时配置
/// - `listImages`：列出当前仓储中所有可用本地图片
/// - `fetchImage`：读取本地图片并返回 Base64 Data URL 及性能/膨胀指标
/// - `customActionHandler`：供宿主按需扩展自定义 JSBridge 动作
@MainActor
public final class LocalImageJSBridgeHandler: NSObject, WKScriptMessageHandlerWithReply {
    public static let handlerName = "localImageBridge"

    public typealias CustomActionHandler = @MainActor (String, [String: Any]) async -> (Any?, String?)?

    private let repository: LocalImageRepository
    private let runtimeConfigProvider: @MainActor () -> [String: Any]
    private let customActionHandler: CustomActionHandler?

    public init(
        repository: LocalImageRepository,
        runtimeConfigProvider: @escaping @MainActor () -> [String: Any] = { [:] },
        customActionHandler: CustomActionHandler? = nil
    ) {
        self.repository = repository
        self.runtimeConfigProvider = runtimeConfigProvider
        self.customActionHandler = customActionHandler
        super.init()
    }

    public func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) async -> (Any?, String?) {
        guard let body = message.body as? [String: Any],
              let action = body["action"] as? String else {
            return (nil, "无效的 bridge 请求体，缺少 action 字段")
        }

        if let customResult = await customActionHandler?(action, body) {
            return customResult
        }

        switch action {
        case "getRuntimeConfig":
            return (runtimeConfigProvider(), nil)

        case "listImages":
            return handleListImages()

        case "fetchImage":
            return await handleFetchImage(body: body)

        default:
            return (nil, "未知 action: \(action)")
        }
    }

    private func handleListImages() -> (Any?, String?) {
        let items = repository.listImages()
        let encoded = items.map { item -> [String: Any] in
            [
                "id": item.id,
                "scope": item.scope.rawValue,
                "scopeDisplayName": item.scope.displayName,
                "relativePath": item.relativePath,
                "fileName": item.fileName,
                "mimeType": item.mimeType,
                "byteSize": item.byteSize,
                "note": item.note,
            ]
        }
        return (["items": encoded], nil)
    }

    private func handleFetchImage(body: [String: Any]) async -> (Any?, String?) {
        guard let scopeRaw = body["scope"] as? String,
              let scope = ImageSourceScope(rawValue: scopeRaw),
              let relativePath = body["relativePath"] as? String else {
            return (nil, "fetchImage 缺少有效的 scope 或 relativePath")
        }

        let clock = ContinuousClock()
        let startInstant = clock.now
        let repository = self.repository

        do {
            let result = try await Task.detached(priority: .userInitiated) {
                let payload = try repository.loadImage(scope: scope, relativePath: relativePath)
                let base64 = payload.data.base64EncodedString()
                let dataUrl = "data:\(payload.mimeType);base64,\(base64)"
                return (
                    mimeType: payload.mimeType,
                    byteSize: payload.data.count,
                    base64Length: base64.utf8.count,
                    dataUrl: dataUrl,
                    fileName: payload.fileURL.lastPathComponent
                )
            }.value

            let elapsed = startInstant.duration(to: clock.now)
            let durationMs = Double(elapsed.components.seconds) * 1000.0
                + Double(elapsed.components.attoseconds) / 1e15
            let reply: [String: Any] = [
                "scope": scope.rawValue,
                "relativePath": relativePath,
                "fileName": result.fileName,
                "mimeType": result.mimeType,
                "byteSize": result.byteSize,
                "base64Length": result.base64Length,
                "overheadPercent": result.byteSize > 0
                    ? Int(((Double(result.base64Length) / Double(result.byteSize)) - 1.0) * 100.0)
                    : 0,
                "nativeDurationMs": (durationMs * 100).rounded() / 100,
                "dataUrl": result.dataUrl,
            ]
            return (reply, nil)
        } catch {
            return (nil, error.localizedDescription)
        }
    }
}
