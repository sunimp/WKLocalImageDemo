//
//  WKSchemeAssetHandler.swift
//  WKSchemeAssetHandler
//
//  Created by Sun on 2026/12/2.
//

import Foundation
import WebKit
import WKLocalAssetCore

/// 提供给自定义路由插件的响应上下文。
@MainActor
public struct WKSchemeRouteContext {
    public let url: URL
    public let host: String
    public let method: String
    public let query: [String: String]
    public let request: URLRequest
    public let origin: String?
    public let corsPolicy: CORSPolicy

    private let finishBlock: (Int, [String: String], Data) -> Void
    private let startStreamBlock: (@escaping @MainActor (WKSchemeStreamWriter) async -> Void) -> Void

    init(
        url: URL,
        host: String,
        method: String,
        query: [String: String],
        request: URLRequest,
        origin: String?,
        corsPolicy: CORSPolicy,
        finishBlock: @escaping (Int, [String: String], Data) -> Void,
        startStreamBlock: @escaping (@escaping @MainActor (WKSchemeStreamWriter) async -> Void) -> Void
    ) {
        self.url = url
        self.host = host
        self.method = method
        self.query = query
        self.request = request
        self.origin = origin
        self.corsPolicy = corsPolicy
        self.finishBlock = finishBlock
        self.startStreamBlock = startStreamBlock
    }

    /// 以标准 HTTP 响应完成本次请求（自动补齐 CORS 头）。
    public func finish(statusCode: Int, headers: [String: String] = [:], body: Data = Data()) {
        var merged = corsPolicy.responseHeaders(forRequestOrigin: origin)
        for (k, v) in headers {
            merged[k] = v
        }
        merged["Content-Length"] = String(body.count)
        merged["X-Bridge-Strategy"] = "WKURLSchemeHandler"
        finishBlock(statusCode, merged, body)
    }

    /// 启动异步分块流式输出，自动响应 `webView(_:stop:)` 取消。
    public func startStreaming(_ body: @escaping @MainActor (WKSchemeStreamWriter) async -> Void) {
        startStreamBlock(body)
    }
}

/// 分块流式写入器，每次写入前自动校验 task 是否已被 `webView(_:stop:)` 取消。
@MainActor
public final class WKSchemeStreamWriter {
    private let isAlive: () -> Bool
    private let sendHeaderBlock: (HTTPURLResponse) -> Void
    private let sendChunkBlock: (Data) -> Void
    private let finishBlock: () -> Void

    init(
        isAlive: @escaping () -> Bool,
        sendHeaderBlock: @escaping (HTTPURLResponse) -> Void,
        sendChunkBlock: @escaping (Data) -> Void,
        finishBlock: @escaping () -> Void
    ) {
        self.isAlive = isAlive
        self.sendHeaderBlock = sendHeaderBlock
        self.sendChunkBlock = sendChunkBlock
        self.finishBlock = finishBlock
    }

    public var isActive: Bool {
        isAlive()
    }

    public func sendResponse(url: URL, statusCode: Int, headers: [String: String]) -> Bool {
        guard isAlive(),
              let response = HTTPURLResponse(
                  url: url,
                  statusCode: statusCode,
                  httpVersion: "HTTP/1.1",
                  headerFields: headers
              ) else {
            return false
        }
        sendHeaderBlock(response)
        return true
    }

    public func sendChunk(_ data: Data) -> Bool {
        guard isAlive() else { return false }
        sendChunkBlock(data)
        return true
    }

    public func finish() {
        guard isAlive() else { return }
        finishBlock()
    }
}

/// 自定义路由插件协议：外部项目可按需扩展离线 API、动态二维码、流式媒体等路由，不污染核心处理器。
@MainActor
public protocol WKSchemeRoutePlugin: AnyObject {
    /// 返回 `true` 表示该插件已接管本次请求。
    func handle(context: WKSchemeRouteContext) -> Bool
}

/// 可复用的 `WKURLSchemeHandler` 本地资源处理器。
///
/// 内置通用能力：
/// - Bundle / Sandbox 文件安全读取（自动防路径穿越）
/// - 完整 CORS 白名单与 `OPTIONS` Preflight 204 响应
/// - ImageIO 按需下采样（`?w=<px>&q=<quality>`）
/// - 条件缓存 `ETag` / `If-None-Match` → `304 Not Modified`
/// - HTTP `Range` 分片 → `206 Partial Content`
/// - `activeTasks` 生命周期保护，杜绝 `webView(_:stop:)` 后重复回调崩溃
/// - `plugins` 扩展点，按需挂载业务自定义路由
@MainActor
public final class LocalImageSchemeHandler: NSObject, WKURLSchemeHandler {
    public static let defaultScheme = "app-local"

    public let scheme: String
    private let repository: LocalImageRepository
    private let corsPolicy: CORSPolicy
    private let plugins: [any WKSchemeRoutePlugin]

    private var activeTasks: [ObjectIdentifier: any WKURLSchemeTask] = [:]
    private var streamingJobs: [ObjectIdentifier: Task<Void, Never>] = [:]

    public init(
        scheme: String = LocalImageSchemeHandler.defaultScheme,
        repository: LocalImageRepository,
        corsPolicy: CORSPolicy = CORSPolicy(),
        plugins: [any WKSchemeRoutePlugin] = []
    ) {
        self.scheme = scheme
        self.repository = repository
        self.corsPolicy = corsPolicy
        self.plugins = plugins
        super.init()
    }

    public func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        activeTasks[taskID] = urlSchemeTask

        guard let url = urlSchemeTask.request.url else {
            finishJSONError(
                taskID: taskID,
                url: URL(string: "\(scheme)://invalid")!,
                statusCode: 400,
                message: "请求缺少 URL",
                origin: nil
            )
            return
        }

        let request = urlSchemeTask.request
        let origin = request.value(forHTTPHeaderField: "Origin")
        let method = (request.httpMethod ?? "GET").uppercased()

        if method == "OPTIONS" {
            let requestedHeaders = request.value(forHTTPHeaderField: "Access-Control-Request-Headers")
            var headers = corsPolicy.responseHeaders(
                forRequestOrigin: origin,
                requestedHeaders: requestedHeaders,
                isPreflight: true
            )
            headers["X-Bridge-Strategy"] = "WKURLSchemeHandler"
            finishResponse(taskID: taskID, url: url, statusCode: 204, headers: headers, body: Data())
            return
        }

        let host = (url.host ?? "").lowercased()
        let query = Self.queryDictionary(from: url)

        // 优先尝试自定义路由插件
        if !plugins.isEmpty {
            let context = WKSchemeRouteContext(
                url: url,
                host: host,
                method: method,
                query: query,
                request: request,
                origin: origin,
                corsPolicy: corsPolicy,
                finishBlock: { [weak self] statusCode, headers, body in
                    self?.finishResponse(
                        taskID: taskID,
                        url: url,
                        statusCode: statusCode,
                        headers: headers,
                        body: body
                    )
                },
                startStreamBlock: { [weak self] body in
                    self?.startStreamingJob(taskID: taskID, body: body)
                }
            )
            for plugin in plugins where plugin.handle(context: context) {
                return
            }
        }

        handleImageRoute(
            taskID: taskID,
            url: url,
            host: host,
            query: query,
            request: request,
            origin: origin
        )
    }

    public func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        activeTasks.removeValue(forKey: taskID)
        streamingJobs.removeValue(forKey: taskID)?.cancel()
    }

    private func startStreamingJob(
        taskID: ObjectIdentifier,
        body: @escaping @MainActor (WKSchemeStreamWriter) async -> Void
    ) {
        let writer = WKSchemeStreamWriter(
            isAlive: { [weak self] in
                guard let self else { return false }
                return self.activeTasks[taskID] != nil
            },
            sendHeaderBlock: { [weak self] response in
                self?.activeTasks[taskID]?.didReceive(response)
            },
            sendChunkBlock: { [weak self] data in
                self?.activeTasks[taskID]?.didReceive(data)
            },
            finishBlock: { [weak self] in
                if let task = self?.activeTasks.removeValue(forKey: taskID) {
                    task.didFinish()
                }
            }
        )

        let job = Task { @MainActor [weak self] in
            defer { self?.streamingJobs.removeValue(forKey: taskID) }
            await body(writer)
        }
        streamingJobs[taskID] = job
    }

    private func handleImageRoute(
        taskID: ObjectIdentifier,
        url: URL,
        host: String,
        query: [String: String],
        request: URLRequest,
        origin: String?
    ) {
        guard let scope = ImageSourceScope(rawValue: host) else {
            finishJSONError(
                taskID: taskID,
                url: url,
                statusCode: 400,
                message: "未知路由/来源域 host: \(host)",
                origin: origin
            )
            return
        }

        let relativePath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let targetWidth = query["w"].flatMap(Int.init)
        let quality = query["q"].flatMap(Double.init).map { $0 > 1 ? $0 / 100.0 : $0 } ?? 0.82
        let ifNoneMatch = request.value(forHTTPHeaderField: "If-None-Match")
        let rangeHeader = request.value(forHTTPHeaderField: "Range")

        let repository = self.repository
        let corsPolicy = self.corsPolicy

        Task { @MainActor [weak self] in
            let loadResult: Result<(Data, String, String, Int, String), any Error> = await Task
                .detached(priority: .userInitiated) {
                    Result {
                        let payload = try repository.loadImage(scope: scope, relativePath: relativePath)
                        let originalSize = payload.data.count
                        if let targetWidth, targetWidth >= 32,
                           let transformed = MediaAndTransformService.downsampleImage(
                               data: payload.data,
                               maxPixelSize: targetWidth,
                               quality: quality
                           ) {
                            return (
                                transformed.data,
                                transformed.mimeType,
                                payload.fileURL.lastPathComponent,
                                originalSize,
                                "downsample-\(targetWidth)px"
                            )
                        }
                        return (
                            payload.data,
                            payload.mimeType,
                            payload.fileURL.lastPathComponent,
                            originalSize,
                            "original"
                        )
                    }
                }.value

            guard let self else { return }
            switch loadResult {
            case let .success((data, mimeType, fileName, originalSize, variant)):
                let etag = MediaAndTransformService.computeETag(for: data, variant: variant)
                var headers = corsPolicy.responseHeaders(forRequestOrigin: origin)
                headers["ETag"] = etag
                headers["Accept-Ranges"] = "bytes"
                headers["Cache-Control"] = "no-cache"
                headers["X-Bridge-Strategy"] = "WKURLSchemeHandler"
                headers["X-Image-Scope"] = scope.rawValue
                headers["X-Resolved-File"] = fileName
                headers["X-Image-Transform"] = variant
                headers["X-Original-Size"] = String(originalSize)

                if let ifNoneMatch, ifNoneMatch == etag {
                    headers["Content-Length"] = "0"
                    self.finishResponse(taskID: taskID, url: url, statusCode: 304, headers: headers, body: Data())
                    return
                }

                if let rangeHeader, let spec = ByteRangeSpec.parse(rangeHeader, totalLength: data.count) {
                    let slice = data.subdata(in: spec.start..<(spec.end + 1))
                    headers["Content-Type"] = mimeType
                    headers["Content-Length"] = String(slice.count)
                    headers["Content-Range"] = "bytes \(spec.start)-\(spec.end)/\(data.count)"
                    self.finishResponse(taskID: taskID, url: url, statusCode: 206, headers: headers, body: slice)
                    return
                }

                headers["Content-Type"] = mimeType
                headers["Content-Length"] = String(data.count)
                self.finishResponse(taskID: taskID, url: url, statusCode: 200, headers: headers, body: data)

            case let .failure(error as LocalImageError):
                let statusCode: Int = switch error {
                case .pathTraversalBlocked: 403
                case .fileNotFound: 404
                case .invalidScope, .invalidPath: 400
                case .readFailed: 500
                }
                self.finishJSONError(
                    taskID: taskID,
                    url: url,
                    statusCode: statusCode,
                    message: error.localizedDescription,
                    origin: origin
                )

            case let .failure(error):
                self.finishJSONError(
                    taskID: taskID,
                    url: url,
                    statusCode: 500,
                    message: error.localizedDescription,
                    origin: origin
                )
            }
        }
    }

    private func finishResponse(
        taskID: ObjectIdentifier,
        url: URL,
        statusCode: Int,
        headers: [String: String],
        body: Data
    ) {
        guard let task = activeTasks.removeValue(forKey: taskID) else { return }

        guard let response = HTTPURLResponse(
            url: url,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        ) else {
            task.didFailWithError(LocalImageError.readFailed("构造 HTTPURLResponse 失败"))
            return
        }

        task.didReceive(response)
        if !body.isEmpty {
            task.didReceive(body)
        }
        task.didFinish()
    }

    private func finishJSONError(
        taskID: ObjectIdentifier,
        url: URL,
        statusCode: Int,
        message: String,
        origin: String?
    ) {
        var headers = corsPolicy.responseHeaders(forRequestOrigin: origin)
        headers["Content-Type"] = "application/json; charset=utf-8"
        headers["X-Bridge-Strategy"] = "WKURLSchemeHandler"
        let payload = (try? JSONSerialization.data(withJSONObject: ["error": message])) ?? Data()
        headers["Content-Length"] = String(payload.count)
        finishResponse(taskID: taskID, url: url, statusCode: statusCode, headers: headers, body: payload)
    }

    private static func queryDictionary(from url: URL) -> [String: String] {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            return [:]
        }
        var dict: [String: String] = [:]
        for item in items {
            dict[item.name] = item.value ?? ""
        }
        return dict
    }
}
