//
//  LocalImageWebViewModel.swift
//  LocalImageBridgeKit
//
//  Created by Sun on 2026/12/2.
//

import CoreGraphics
import Foundation
import Observation
import UIKit
import WKLocalAssetKit

/// 基于 iOS 17 `@Observable` 与 Swift Concurrency 协调三种本地图片桥接方案与双 Loopback 服务。
@Observable
@MainActor
public final class LocalImageWebViewModel {
    public private(set) var webOriginURL: URL?
    public private(set) var imageServerBaseURL = ""
    public private(set) var statusMessage = "正在启动本地桥接服务..."
    public private(set) var reloadToken = UUID()

    /// Native 侧管理的本地图片列表与当前选中项，选中变化会实时推送给 WKWebView H5 去 fetch。
    public private(set) var images: [LocalImageItem] = []
    public var selectedScopeFilter: ImageSourceScope?
    public private(set) var selectedImage: LocalImageItem?

    public let repository: LocalImageRepository
    public let schemeName: String
    public private(set) var schemeHandler: LocalImageSchemeHandler?
    public private(set) var jsBridgeHandler: LocalImageJSBridgeHandler?

    @ObservationIgnored
    private var staticWebServer: StaticWebHTTPServer?
    @ObservationIgnored
    private var imageHTTPServer: LocalImageHTTPServer?

    public init(
        bundle: Bundle = .main,
        schemeName: String = LocalImageSchemeHandler.defaultScheme
    ) {
        self.repository = LocalImageRepository.makeDefault(bundle: bundle)
        self.schemeName = schemeName

        let webDistURL = (bundle.resourceURL ?? bundle.bundleURL)
            .appending(path: "WebDist", directoryHint: .isDirectory)
        self.staticWebServer = StaticWebHTTPServer(webRootDirectory: webDistURL)
    }

    public var filteredImages: [LocalImageItem] {
        guard let selectedScopeFilter else { return images }
        return images.filter { $0.scope == selectedScopeFilter }
    }

    /// 启动双 Loopback 服务并初始化三种桥接通道。
    public func startServices() async {
        do {
            try repository.prepareSandboxSeedsIfNeeded()
            refreshImages()

            guard let staticWebServer else { return }
            let webPort = try await staticWebServer.start()
            let origin = "http://127.0.0.1:\(webPort)"

            let corsPolicy = CORSPolicy(allowedOrigins: [origin])

            let imageServer = LocalImageHTTPServer(
                repository: repository,
                corsPolicy: corsPolicy
            )
            let imagePort = try await imageServer.start()
            self.imageHTTPServer = imageServer

            self.schemeHandler = LocalImageSchemeHandler(
                scheme: schemeName,
                repository: repository,
                corsPolicy: corsPolicy,
                plugins: [DemoSchemeRoutesPlugin(repository: repository)]
            )

            self.jsBridgeHandler = LocalImageJSBridgeHandler(repository: repository) { [weak self] in
                self?.buildRuntimeConfig() ?? [:]
            }

            self.imageServerBaseURL = "http://127.0.0.1:\(imagePort)"
            self.webOriginURL = URL(string: "\(origin)/index.html")
            self.statusMessage = "H5 :\(webPort) · Image API :\(imagePort) · \(schemeName)://"
        } catch {
            self.statusMessage = "启动失败: \(error.localizedDescription)"
        }
    }

    public func refreshImages() {
        let latest = repository.listImages()
        images = latest
        if selectedImage == nil || !latest.contains(where: { $0.id == selectedImage?.id }) {
            selectedImage = latest.first
        }
    }

    public func selectImage(_ item: LocalImageItem) {
        selectedImage = item
    }

    /// Native 侧直接加载缩略图用于 SwiftUI 展示。
    public func loadNativeThumbnail(for item: LocalImageItem) -> UIImage? {
        guard let payload = try? repository.loadImage(scope: item.scope, relativePath: item.relativePath) else {
            return nil
        }
        return UIImage(data: payload.data)
    }

    /// 在 Native 侧动态生成一张带时间戳的沙盒 PNG 并立刻选中（同步驱动 H5 fetch）。
    public func createDynamicSandboxImage() {
        let now = Date.now
        let timestamp = Int(now.timeIntervalSince1970)
        let fileName = "native-sandbox-\(timestamp).png"
        let title = "Native Sandbox PNG"
        let subtitle = now.formatted(.iso8601)

        guard let pngData = renderSandboxPNG(title: title, subtitle: subtitle) else { return }
        if let created = try? repository.saveSandboxImage(
            data: pngData,
            fileName: fileName,
            scope: .sandboxDocuments
        ) {
            selectedScopeFilter = nil
            refreshImages()
            selectedImage = created
        }
    }

    /// 结构化并发监听 App 回前台通知流，自动确保 Loopback HTTP Server 存活。
    public func observeForegroundRecovery() async {
        for await _ in NotificationCenter.default.notifications(named: UIApplication.willEnterForegroundNotification) {
            await recoverLoopbackServersIfNeeded()
        }
    }

    public func buildRuntimeConfig() -> [String: Any] {
        var config: [String: Any] = [
            "scheme": schemeName,
            "jsBridgeHandler": LocalImageJSBridgeHandler.handlerName,
            "webOrigin": staticWebServer?.baseURLString ?? "",
            "loopbackBaseUrl": imageHTTPServer?.baseURLString ?? "",
            "loopbackToken": imageHTTPServer?.authToken ?? "",
            "iosVersion": UIDevice.current.systemVersion,
        ]
        if let selectedImage {
            config["initialImageId"] = selectedImage.id
        }
        return config
    }

    public func reloadWebView() {
        reloadToken = UUID()
    }

    private func recoverLoopbackServersIfNeeded() async {
        do {
            if let staticWebServer, !staticWebServer.isRunning {
                _ = try await staticWebServer.start()
            }
            if let imageHTTPServer, !imageHTTPServer.isRunning {
                let newPort = try await imageHTTPServer.start()
                imageServerBaseURL = "http://127.0.0.1:\(newPort)"
            }
        } catch {
            statusMessage = "前台恢复服务失败: \(error.localizedDescription)"
        }
    }

    private func renderSandboxPNG(title: String, subtitle: String) -> Data? {
        let size = CGSize(width: 800, height: 480)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        let image = renderer.image { ctx in
            let cgContext = ctx.cgContext
            let colors = [
                UIColor(red: 0.06, green: 0.17, blue: 0.34, alpha: 1.0).cgColor,
                UIColor(red: 0.04, green: 0.45, blue: 0.46, alpha: 1.0).cgColor,
            ] as CFArray
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors,
                locations: [0.0, 1.0]
            ) {
                cgContext.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: size.width, y: size.height),
                    options: []
                )
            }

            let badgeAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 22, weight: .semibold),
                .foregroundColor: UIColor(red: 0.56, green: 0.94, blue: 0.85, alpha: 1.0),
            ]
            "WRITTEN BY NATIVE SWIFTUI -> DOCUMENTS".draw(at: CGPoint(x: 44, y: 64), withAttributes: badgeAttrs)

            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 48, weight: .bold),
                .foregroundColor: UIColor.white,
            ]
            title.draw(in: CGRect(x: 44, y: 140, width: size.width - 88, height: 130), withAttributes: titleAttrs)

            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 22, weight: .regular),
                .foregroundColor: UIColor.white.withAlphaComponent(0.84),
            ]
            subtitle.draw(at: CGPoint(x: 44, y: 372), withAttributes: subAttrs)
        }

        return image.pngData()
    }
}
