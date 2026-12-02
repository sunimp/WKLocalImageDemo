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

/// 包装 WKWebView，仅注册 `WKURLSchemeHandler`，加载远端 HTTPS H5 页面。
public struct LocalImageWebView: UIViewRepresentable {
    public let url: URL
    public let schemeName: String
    public let schemeHandler: LocalImageSchemeHandler
    public let schemeConfig: [String: Any]
    public let selectedImage: LocalImageItem?
    public let reloadToken: UUID

    public init(
        url: URL,
        schemeName: String,
        schemeHandler: LocalImageSchemeHandler,
        schemeConfig: [String: Any],
        selectedImage: LocalImageItem?,
        reloadToken: UUID
    ) {
        self.url = url
        self.schemeName = schemeName
        self.schemeHandler = schemeHandler
        self.schemeConfig = schemeConfig
        self.selectedImage = selectedImage
        self.reloadToken = reloadToken
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(reloadToken: reloadToken, selectedImageID: selectedImage?.id)
    }

    public func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.setURLSchemeHandler(schemeHandler, forURLScheme: schemeName)

        let userContentController = WKUserContentController()
        if let jsonData = try? JSONSerialization.data(withJSONObject: schemeConfig),
           let jsonString = String(data: jsonData, encoding: .utf8) {
            let script = WKUserScript(
                source: "window.__NATIVE_SCHEME_CONFIG__ = \(jsonString);",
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
