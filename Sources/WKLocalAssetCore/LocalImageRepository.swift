//
//  LocalImageRepository.swift
//  LocalImageCore
//
//  Created by Sun on 2026/12/2.
//

import Foundation

/// 统一管理 Bundle、Sandbox Documents 与 Sandbox Caches 的本地图片读写与枚举。
public final class LocalImageRepository: Sendable {
    public let bundleDirectory: URL
    public let documentsDirectory: URL
    public let cachesDirectory: URL

    private static let supportedImageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "webp", "gif", "svg", "heic",
    ]

    public init(
        bundleDirectory: URL,
        documentsDirectory: URL,
        cachesDirectory: URL
    ) {
        self.bundleDirectory = bundleDirectory
        self.documentsDirectory = documentsDirectory
        self.cachesDirectory = cachesDirectory
    }

    public static func makeDefault(bundle: Bundle = .main) -> LocalImageRepository {
        let bundleDir = (bundle.resourceURL ?? bundle.bundleURL)
            .appending(path: "SampleImages", directoryHint: .isDirectory)

        return LocalImageRepository(
            bundleDirectory: bundleDir,
            documentsDirectory: URL.documentsDirectory.appending(path: "SandboxImages", directoryHint: .isDirectory),
            cachesDirectory: URL.cachesDirectory.appending(path: "SandboxImages", directoryHint: .isDirectory)
        )
    }

    /// App 启动时准备沙盒目录，并把部分网络素材写入 Documents / Caches 模拟真实的沙盒落地文件。
    public func prepareSandboxSeedsIfNeeded() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: documentsDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: cachesDirectory, withIntermediateDirectories: true)

        let seedMapping: [(sourceName: String, scope: ImageSourceScope, targetName: String)] = [
            ("misty-peaks.jpg", .sandboxDocuments, "sandbox-misty-peaks.jpg"),
            ("dice-transparent.png", .sandboxDocuments, "sandbox-dice-alpha.png"),
            ("river-canyon.jpg", .sandboxCaches, "cache-river-canyon.jpg"),
            ("pug-blanket.webp", .sandboxCaches, "cache-pug-blanket.webp"),
        ]

        for seed in seedMapping {
            let sourceURL = bundleDirectory.appending(path: seed.sourceName, directoryHint: .notDirectory)
            guard fm.fileExists(atPath: sourceURL.path(percentEncoded: false)) else { continue }
            let targetURL = directory(for: seed.scope).appending(path: seed.targetName, directoryHint: .notDirectory)
            if !fm.fileExists(atPath: targetURL.path(percentEncoded: false)) {
                try fm.copyItem(at: sourceURL, to: targetURL)
            }
        }
    }

    public func directory(for scope: ImageSourceScope) -> URL {
        switch scope {
        case .bundle:
            bundleDirectory
        case .sandboxDocuments:
            documentsDirectory
        case .sandboxCaches:
            cachesDirectory
        }
    }

    /// 列出所有可用本地图片（Bundle 展示 4 张，Documents 和 Caches 展示实际落盘文件）。
    public func listImages() -> [LocalImageItem] {
        var items: [LocalImageItem] = []

        let bundlePreferredOrder = [
            ("alpine-valley.jpg", "Bundle · JPEG 高清风景图"),
            ("dice-transparent.png", "Bundle · RGBA 透明通道 PNG"),
            ("pug-blanket.webp", "Bundle · WebP 压缩图"),
            ("forest-waterfall.jpg", "Bundle · JPEG 森林瀑布"),
        ]

        let fm = FileManager.default
        var listedBundleFiles = Set<String>()
        for (fileName, note) in bundlePreferredOrder {
            let url = bundleDirectory.appending(path: fileName, directoryHint: .notDirectory)
            if let size = fileSize(at: url, fm: fm) {
                listedBundleFiles.insert(fileName)
                items.append(
                    LocalImageItem(
                        scope: .bundle,
                        relativePath: fileName,
                        fileName: fileName,
                        mimeType: MIMETypeResolver.mimeType(for: url),
                        byteSize: size,
                        note: note
                    )
                )
            }
        }

        // 兜底：如果测试用自定义 bundleDirectory，列出其中剩余图片。
        if listedBundleFiles.isEmpty {
            items.append(contentsOf: scanDirectory(bundleDirectory, scope: .bundle, notePrefix: "Bundle"))
        }

        items.append(contentsOf: scanDirectory(
            documentsDirectory,
            scope: .sandboxDocuments,
            notePrefix: "Sandbox Documents"
        ))
        items.append(contentsOf: scanDirectory(cachesDirectory, scope: .sandboxCaches, notePrefix: "Sandbox Caches"))
        return items
    }

    public func loadImage(scope: ImageSourceScope, relativePath: String) throws -> LocalImagePayload {
        let root = directory(for: scope)
        let resolvedURL = try SafePathResolver.resolve(relativePath: relativePath, inside: root)

        guard FileManager.default.fileExists(atPath: resolvedURL.path(percentEncoded: false)) else {
            throw LocalImageError.fileNotFound("\(scope.rawValue)/\(relativePath)")
        }

        do {
            let data = try Data(contentsOf: resolvedURL)
            let mime = MIMETypeResolver.mimeType(for: resolvedURL)
            return LocalImagePayload(data: data, mimeType: mime, fileURL: resolvedURL)
        } catch {
            throw LocalImageError.readFailed(error.localizedDescription)
        }
    }

    /// 将任意二进制图片写入指定沙盒域，返回新条目的元信息。
    public func saveSandboxImage(
        data: Data,
        fileName: String,
        scope: ImageSourceScope = .sandboxDocuments
    ) throws -> LocalImageItem {
        guard scope != .bundle else {
            throw LocalImageError.invalidScope("Bundle 目录只读，请写入沙盒域")
        }

        let root = directory(for: scope)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let targetURL = try SafePathResolver.resolve(relativePath: fileName, inside: root)
        try data.write(to: targetURL, options: .atomic)

        return LocalImageItem(
            scope: scope,
            relativePath: fileName,
            fileName: fileName,
            mimeType: MIMETypeResolver.mimeType(for: targetURL),
            byteSize: data.count,
            note: "\(scope.displayName) · 刚刚动态写入"
        )
    }

    private func scanDirectory(
        _ directory: URL,
        scope: ImageSourceScope,
        notePrefix: String
    ) -> [LocalImageItem] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return urls
            .filter { Self.supportedImageExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                guard let size = fileSize(at: url, fm: fm) else { return nil }
                return LocalImageItem(
                    scope: scope,
                    relativePath: url.lastPathComponent,
                    fileName: url.lastPathComponent,
                    mimeType: MIMETypeResolver.mimeType(for: url),
                    byteSize: size,
                    note: "\(notePrefix) · \(url.pathExtension.uppercased())"
                )
            }
    }

    private func fileSize(at url: URL, fm: FileManager) -> Int? {
        guard let attrs = try? fm.attributesOfItem(atPath: url.path(percentEncoded: false)),
              let number = attrs[.size] as? NSNumber else {
            return nil
        }
        return number.intValue
    }
}
