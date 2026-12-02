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

/// 包装 WKWebView：直接加载真实远端 HTTPS 页面，
/// 在 `.atDocumentStart` 注入一次性 Loopback HTTPS 地址与 Token，
/// 并通过 `WKNavigationDelegate` 仅对本机 `127.0.0.1` 的精确匹配证书放行 TLS challenge。
public struct LocalImageWebView: UIViewRepresentable {
    public let url: URL
    public let loopbackConfig: [String: Any]
    public let tlsIdentity: LoopbackTLSIdentity?
    public let selectedImage: LocalImageItem?
    public let reloadToken: UUID

    public init(
        url: URL,
        loopbackConfig: [String: Any],
        tlsIdentity: LoopbackTLSIdentity?,
        selectedImage: LocalImageItem?,
        reloadToken: UUID
    ) {
        self.url = url
        self.loopbackConfig = loopbackConfig
        self.tlsIdentity = tlsIdentity
        self.selectedImage = selectedImage
        self.reloadToken = reloadToken
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(
            reloadToken: reloadToken,
            selectedImageID: selectedImage?.id,
            tlsIdentity: tlsIdentity
        )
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
        webView.navigationDelegate = context.coordinator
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

    public final class Coordinator: NSObject, WKNavigationDelegate {
        var lastReloadToken: UUID
        var lastSelectedImageID: String?
        let tlsIdentity: LoopbackTLSIdentity?

        init(
            reloadToken: UUID,
            selectedImageID: String?,
            tlsIdentity: LoopbackTLSIdentity?
        ) {
            self.lastReloadToken = reloadToken
            self.lastSelectedImageID = selectedImageID
            self.tlsIdentity = tlsIdentity
        }

        public func webView(
            _ webView: WKWebView,
            didReceive challenge: URLAuthenticationChallenge,
            completionHandler: @escaping @MainActor (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
        ) {
            if let credential = tlsIdentity?.credential(for: challenge) {
                completionHandler(.useCredential, credential)
                return
            }
            completionHandler(.performDefaultHandling, nil)
        }
    }
}
