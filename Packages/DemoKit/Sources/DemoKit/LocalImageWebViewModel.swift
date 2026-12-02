//
//  LocalImageWebViewModel.swift
//  DemoKit
//
//  Created by Sun on 2026/12/2.
//

import CoreGraphics
import Foundation
import Observation
import UIKit
import WKLocalAssetKit

/// 基于 iOS 17 `@Observable` 管理本地图片仓储与 `WKURLSchemeHandler` 实例，
/// WKWebView 直接加载远端 HTTPS React 页面（部署于 GitHub Pages）。
@Observable
@MainActor
public final class LocalImageWebViewModel {
    /// 远端 HTTPS H5 页面地址（GitHub Pages）。
    public static let defaultRemoteHTTPSURL = URL(string: "https://sunimp.github.io/WKLocalImageDemo-Web/")!
    /// CORS 精确白名单 Origin。
    public static let defaultAllowedOrigin = "https://sunimp.github.io"

    public let remoteWebURL: URL
    public let schemeName: String
    public let repository: LocalImageRepository
    public let schemeHandler: LocalImageSchemeHandler

    public private(set) var images: [LocalImageItem] = []
    public var selectedScopeFilter: ImageSourceScope?
    public private(set) var selectedImage: LocalImageItem?
    public private(set) var reloadToken = UUID()

    public init(
        bundle: Bundle = .main,
        remoteWebURL: URL = LocalImageWebViewModel.defaultRemoteHTTPSURL,
        allowedOrigin: String = LocalImageWebViewModel.defaultAllowedOrigin,
        schemeName: String = LocalImageSchemeHandler.defaultScheme
    ) {
        self.remoteWebURL = remoteWebURL
        self.schemeName = schemeName
        let repo = LocalImageRepository.makeDefault(bundle: bundle)
        self.repository = repo

        let corsPolicy = CORSPolicy(allowedOrigins: [allowedOrigin])
        self.schemeHandler = LocalImageSchemeHandler(
            scheme: schemeName,
            repository: repo,
            corsPolicy: corsPolicy,
            plugins: [DemoSchemeRoutesPlugin(repository: repo)]
        )
    }

    public var filteredImages: [LocalImageItem] {
        guard let selectedScopeFilter else { return images }
        return images.filter { $0.scope == selectedScopeFilter }
    }

    public func prepareLocalAssets() {
        try? repository.prepareSandboxSeedsIfNeeded()
        refreshImages()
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

    public func loadNativeThumbnail(for item: LocalImageItem) -> UIImage? {
        guard let payload = try? repository.loadImage(scope: item.scope, relativePath: item.relativePath) else {
            return nil
        }
        return UIImage(data: payload.data)
    }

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

    public func buildSchemeConfig() -> [String: Any] {
        var config: [String: Any] = [
            "scheme": schemeName,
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
