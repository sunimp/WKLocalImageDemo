//
//  LocalImageWebView.swift
//  LocalImageBridgeKit
//
//  Created by Sun on 2026/12/2.
//

import Foundation
import SwiftUI
import WebKit
import WKLocalAssetKit

/// 包装 WKWebView，同时注册：
/// 1. `WKURLSchemeHandler`（方案 1）
/// 2. `WKScriptMessageHandlerWithReply`（方案 2）
/// 3. 启动注入脚本 `window.__NATIVE_BRIDGE_CONFIG__`
/// 4. 响应 Native 选图变化，通过 `window.__ON_NATIVE_SELECT_IMAGE__` 推送给 React H5 执行 fetch
public struct LocalImageWebView: UIViewRepresentable {
    public let url: URL
    public let schemeName: String
    public let schemeHandler: LocalImageSchemeHandler
    public let jsBridgeHandler: LocalImageJSBridgeHandler
    public let runtimeConfig: [String: Any]
    public let selectedImage: LocalImageItem?
    public let reloadToken: UUID

    public init(
        url: URL,
        schemeName: String,
        schemeHandler: LocalImageSchemeHandler,
        jsBridgeHandler: LocalImageJSBridgeHandler,
        runtimeConfig: [String: Any],
        selectedImage: LocalImageItem?,
        reloadToken: UUID
    ) {
        self.url = url
        self.schemeName = schemeName
        self.schemeHandler = schemeHandler
        self.jsBridgeHandler = jsBridgeHandler
        self.runtimeConfig = runtimeConfig
        self.selectedImage = selectedImage
        self.reloadToken = reloadToken
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(reloadToken: reloadToken, selectedImageID: selectedImage?.id)
    }

    public func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true

        // 方案 1：注册自定义 Scheme Handler
        config.setURLSchemeHandler(schemeHandler, forURLScheme: schemeName)

        // 方案 2：注册支持异步返回值的 JSBridge
        let userContentController = WKUserContentController()
        userContentController.addScriptMessageHandler(
            jsBridgeHandler,
            contentWorld: .page,
            name: LocalImageJSBridgeHandler.handlerName
        )

        if let jsonData = try? JSONSerialization.data(withJSONObject: runtimeConfig),
           let jsonString = String(data: jsonData, encoding: .utf8) {
            let script = WKUserScript(
                source: "window.__NATIVE_BRIDGE_CONFIG__ = \(jsonString);",
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            )
            userContentController.addUserScript(script)
        }
        config.userContentController = userContentController

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.isInspectable = true

        webView.load(URLRequest(url: url))
        return webView
    }

    public func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            uiView.load(URLRequest(url: url))
            return
        }

        if let selectedImage, context.coordinator.lastSelectedImageID != selectedImage.id {
            context.coordinator.lastSelectedImageID = selectedImage.id
            pushSelectedImage(selectedImage, to: uiView)
        }
    }

    public static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(
            forName: LocalImageJSBridgeHandler.handlerName
        )
    }

    private func pushSelectedImage(_ item: LocalImageItem, to webView: WKWebView) {
        let payload: [String: Any] = [
            "id": item.id,
            "scope": item.scope.rawValue,
            "scopeDisplayName": item.scope.displayName,
            "relativePath": item.relativePath,
            "fileName": item.fileName,
            "mimeType": item.mimeType,
            "byteSize": item.byteSize,
            "note": item.note,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else {
            return
        }
        webView.evaluateJavaScript("window.__ON_NATIVE_SELECT_IMAGE__?.(\(json));")
    }

    public final class Coordinator {
        var lastReloadToken: UUID
        var lastSelectedImageID: String?

        init(reloadToken: UUID, selectedImageID: String?) {
            self.lastReloadToken = reloadToken
            self.lastSelectedImageID = selectedImageID
        }
    }
}
