//
//  LocalImageWebView.swift
//  DemoKit
//
//  Created by Sun on 2026/12/2.
//

import Foundation
import SwiftUI
import WebKit
import WKLocalAssetKit

/// 包装 WKWebView：直接加载真实远端 HTTPS 页面，并在 `.atDocumentStart` 注入一次性 Loopback 地址与 Token。
public struct LocalImageWebView: UIViewRepresentable {
    public let url: URL
    public let loopbackConfig: [String: Any]
    public let selectedImage: LocalImageItem?
    public let reloadToken: UUID

    public init(
        url: URL,
        loopbackConfig: [String: Any],
        selectedImage: LocalImageItem?,
        reloadToken: UUID
    ) {
        self.url = url
        self.loopbackConfig = loopbackConfig
        self.selectedImage = selectedImage
        self.reloadToken = reloadToken
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(reloadToken: reloadToken, selectedImageID: selectedImage?.id)
    }

    public func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true

        let userContentController = WKUserContentController()
        if let jsonData = try? JSONSerialization.data(withJSONObject: loopbackConfig),
           let jsonString = String(data: jsonData, encoding: .utf8) {
            let script = WKUserScript(
                source: "window.__NATIVE_LOOPBACK_CONFIG__ = \(jsonString);",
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

        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        webView.load(request)
        return webView
    }

    public func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            uiView.load(request)
            return
        }

        if let selectedImage, context.coordinator.lastSelectedImageID != selectedImage.id {
            context.coordinator.lastSelectedImageID = selectedImage.id
            pushSelectedImage(selectedImage, to: uiView)
        }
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
