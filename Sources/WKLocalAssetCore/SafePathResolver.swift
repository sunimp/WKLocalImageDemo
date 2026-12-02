//
//  SafePathResolver.swift
//  LocalImageCore
//
//  Created by Sun on 2026/12/2.
//

import Foundation

/// 防止 `../`、URL 编码穿越、空字节和越界符号链接的路径解析器。
public enum SafePathResolver {
    public static func resolve(relativePath: String, inside rootDirectory: URL) throws -> URL {
        guard !relativePath.isEmpty else {
            throw LocalImageError.invalidPath(relativePath)
        }

        // 先做百分号解码，避免 %2e%2e 绕过。
        let decoded = relativePath.removingPercentEncoding ?? relativePath
        guard !decoded.contains("\0") else {
            throw LocalImageError.invalidPath(relativePath)
        }

        // 去掉前导斜杠，拒绝显式穿越片段。
        let trimmed = decoded.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty else {
            throw LocalImageError.invalidPath(relativePath)
        }

        let components = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        if components.contains("..") || components.contains(".") || components.contains("") {
            throw LocalImageError.pathTraversalBlocked(relativePath)
        }

        let canonicalRoot = rootDirectory.standardizedFileURL.resolvingSymlinksInPath()
        let candidate = canonicalRoot
            .appending(path: trimmed, directoryHint: .inferFromPath)
            .standardizedFileURL
            .resolvingSymlinksInPath()

        let rawRootPath = canonicalRoot.path(percentEncoded: false)
        let rootPath = rawRootPath.hasSuffix("/") ? rawRootPath : rawRootPath + "/"
        guard candidate.path(percentEncoded: false).hasPrefix(rootPath) else {
            throw LocalImageError.pathTraversalBlocked(relativePath)
        }

        return candidate
    }
}
