//
//  ImageSourceScope.swift
//  LocalImageCore
//
//  Created by Sun on 2026/12/2.
//

import Foundation

/// 本地图片的存储来源域。
public enum ImageSourceScope: String, CaseIterable, Codable, Sendable {
    /// 主 App Bundle 内预置资源（SampleImages 目录）。
    case bundle
    /// 沙盒 Documents/SandboxImages 目录。
    case sandboxDocuments = "sandbox-documents"
    /// 沙盒 Library/Caches/SandboxImages 目录。
    case sandboxCaches = "sandbox-caches"

    public var displayName: String {
        switch self {
        case .bundle:
            "App Bundle"
        case .sandboxDocuments:
            "Sandbox Documents"
        case .sandboxCaches:
            "Sandbox Caches"
        }
    }
}

/// 一张可供 H5 fetch 的本地图片元信息。
public struct LocalImageItem: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let scope: ImageSourceScope
    public let relativePath: String
    public let fileName: String
    public let mimeType: String
    public let byteSize: Int
    public let note: String

    public init(
        scope: ImageSourceScope,
        relativePath: String,
        fileName: String,
        mimeType: String,
        byteSize: Int,
        note: String
    ) {
        self.id = "\(scope.rawValue)/\(relativePath)"
        self.scope = scope
        self.relativePath = relativePath
        self.fileName = fileName
        self.mimeType = mimeType
        self.byteSize = byteSize
        self.note = note
    }
}

/// 读取后的本地图片二进制与元信息。
public struct LocalImagePayload: Sendable {
    public let data: Data
    public let mimeType: String
    public let fileURL: URL

    public init(data: Data, mimeType: String, fileURL: URL) {
        self.data = data
        self.mimeType = mimeType
        self.fileURL = fileURL
    }
}

/// 本地资源解析/读取错误。
public enum LocalImageError: Error, LocalizedError, Equatable, Sendable {
    case invalidScope(String)
    case invalidPath(String)
    case pathTraversalBlocked(String)
    case fileNotFound(String)
    case readFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidScope(scope):
            "未知的图片来源域: \(scope)"
        case let .invalidPath(path):
            "非法文件路径: \(path)"
        case let .pathTraversalBlocked(path):
            "拒绝越权路径访问: \(path)"
        case let .fileNotFound(path):
            "未找到本地图片: \(path)"
        case let .readFailed(reason):
            "读取图片失败: \(reason)"
        }
    }
}
