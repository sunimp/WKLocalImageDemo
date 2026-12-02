//
//  LocalAssetHTTPServer.swift
//  WKLoopbackAssetServer
//
//  Created by Sun on 2026/12/2.
//

import Foundation
import WKLocalAssetCore

/// 可复用的 Loopback 自定义路由插件协议：宿主可按需扩展离线 API、动态二维码、流式媒体等。
public protocol WKLoopbackRoutePlugin: Sendable {
    func handle(
        request: LoopbackHTTPRequest,
        corsHeaders: [String: String]
    ) async -> LoopbackHTTPResponse?
}

/// 面向 `https://` WKWebView 的可复用本地资源 Loopback HTTP 服务。
///
/// 内置通用能力：
/// - 仅监听 `127.0.0.1:<随机端口>`（W3C / WebKit 豁免 HTTPS Mixed Content 拦截）
/// - 完整 CORS 白名单与 `OPTIONS 204` Preflight
/// - 一次性 Token 鉴权（支持 `Authorization: Bearer <token>` 与 `?token=<token>`）
/// - `GET /images/<scope>/<path>[?w=240&q=82]`：Bundle/Sandbox 安全读取 + ImageIO 按需下采样 + `ETag 304` + `Range 206`
/// - `GET /health`：前台保活健康检查
/// - `plugins` 扩展点：按需挂载自定义业务路由
public final class LocalAssetHTTPServer: Sendable {
    public let authToken: String
    public let tlsIdentity: LoopbackTLSIdentity?
    private let server: LoopbackHTTPServer

    public init(
        repository: LocalImageRepository,
        corsPolicy: CORSPolicy = CORSPolicy(),
        authToken: String = UUID().uuidString.replacingOccurrences(of: "-", with: ""),
        tlsIdentity: LoopbackTLSIdentity? = nil,
        plugins: [any WKLoopbackRoutePlugin] = []
    ) {
        self.authToken = authToken
        self.tlsIdentity = tlsIdentity
        let token = authToken

        self.server = LoopbackHTTPServer(tlsIdentity: tlsIdentity) { request in
            let origin = request.header("origin")

            // CORS Preflight 放行并回显 Allow-Headers
            if request.method == "OPTIONS" {
                var headers = corsPolicy.responseHeaders(
                    forRequestOrigin: origin,
                    requestedHeaders: request.header("access-control-request-headers"),
                    isPreflight: true
                )
                headers["X-Bridge-Strategy"] = "LoopbackHTTPServer"
                return LoopbackHTTPResponse(statusCode: 204, headers: headers)
            }

            let baseCORS = corsPolicy.responseHeaders(forRequestOrigin: origin)

            // 健康检查接口免鉴权
            if request.path == "/health" {
                var headers = baseCORS
                headers["Content-Type"] = "application/json; charset=utf-8"
                return LoopbackHTTPResponse(statusCode: 200, headers: headers, body: Data(#"{"ok":true}"#.utf8))
            }

            // 校验一次性 Token（防同机其他进程越权）
            let authHeader = request.header("authorization")
            let bearerToken = authHeader?.hasPrefix("Bearer ") == true
                ? String(authHeader!.dropFirst("Bearer ".count))
                : nil
            let queryToken = request.queryItems["token"]

            let authMode: String
            if bearerToken == token {
                authMode = "authorization-bearer"
            } else if queryToken == token {
                authMode = "query-token"
            } else {
                var headers = baseCORS
                headers["Content-Type"] = "application/json; charset=utf-8"
                headers["X-Bridge-Strategy"] = "LoopbackHTTPServer"
                return LoopbackHTTPResponse(
                    statusCode: 401,
                    headers: headers,
                    body: Data(#"{"error":"Missing or invalid loopback token"}"#.utf8)
                )
            }

            // 优先匹配自定义插件路由
            var pluginCORS = baseCORS
            pluginCORS["X-Bridge-Strategy"] = "LoopbackHTTPServer"
            pluginCORS["X-Auth-Mode"] = authMode
            for plugin in plugins {
                if let response = await plugin.handle(request: request, corsHeaders: pluginCORS) {
                    return response
                }
            }

            // 内置核心路由：GET/HEAD /images/<scope>/<relativePath>
            guard request.method == "GET" || request.method == "HEAD" else {
                var headers = pluginCORS
                headers["Content-Type"] = "application/json; charset=utf-8"
                return LoopbackHTTPResponse(
                    statusCode: 405,
                    headers: headers,
                    body: Data(#"{"error":"Method Not Allowed"}"#.utf8)
                )
            }

            return Self.handleImageRequest(
                request: request,
                repository: repository,
                baseHeaders: pluginCORS
            )
        }
    }

    public var port: UInt16? {
        server.port
    }

    public var baseURLString: String? {
        server.baseURLString
    }

    public var isRunning: Bool {
        server.isRunning
    }

    @discardableResult
    public func start() async throws -> UInt16 {
        try await server.start()
    }

    public func stop() {
        server.stop()
    }

    private static func handleImageRequest(
        request: LoopbackHTTPRequest,
        repository: LocalImageRepository,
        baseHeaders: [String: String]
    ) -> LoopbackHTTPResponse {
        let trimmed = request.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let segments = trimmed.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false)
        guard segments.count == 3,
              segments[0] == "images",
              let scope = ImageSourceScope(rawValue: String(segments[1])) else {
            var headers = baseHeaders
            headers["Content-Type"] = "application/json; charset=utf-8"
            return LoopbackHTTPResponse(
                statusCode: 400,
                headers: headers,
                body: Data(#"{"error":"Expected /images/<scope>/<relativePath>"}"#.utf8)
            )
        }

        let relativePath = String(segments[2])
        let targetWidth = request.queryItems["w"].flatMap(Int.init)
        let quality = request.queryItems["q"].flatMap(Double.init).map { $0 > 1 ? $0 / 100.0 : $0 } ?? 0.82
        let ifNoneMatch = request.header("if-none-match")
        let rangeHeader = request.header("range")

        do {
            let payload = try repository.loadImage(scope: scope, relativePath: relativePath)
            let originalSize = payload.data.count

            let data: Data
            let mimeType: String
            let variant: String
            if let targetWidth, targetWidth >= 32,
               let transformed = MediaAndTransformService.downsampleImage(
                   data: payload.data,
                   maxPixelSize: targetWidth,
                   quality: quality
               ) {
                data = transformed.data
                mimeType = transformed.mimeType
                variant = "downsample-\(targetWidth)px"
            } else {
                data = payload.data
                mimeType = payload.mimeType
                variant = "original"
            }

            let etag = MediaAndTransformService.computeETag(for: data, variant: variant)
            var headers = baseHeaders
            headers["ETag"] = etag
            headers["Accept-Ranges"] = "bytes"
            headers["Cache-Control"] = "no-cache"
            headers["X-Image-Scope"] = scope.rawValue
            headers["X-Resolved-File"] = payload.fileURL.lastPathComponent
            headers["X-Image-Transform"] = variant
            headers["X-Original-Size"] = String(originalSize)

            if let ifNoneMatch, ifNoneMatch == etag {
                headers["Content-Length"] = "0"
                return LoopbackHTTPResponse(statusCode: 304, headers: headers)
            }

            if let rangeHeader, let spec = ByteRangeSpec.parse(rangeHeader, totalLength: data.count) {
                let slice = data.subdata(in: spec.start..<(spec.end + 1))
                headers["Content-Type"] = mimeType
                headers["Content-Range"] = "bytes \(spec.start)-\(spec.end)/\(data.count)"
                return LoopbackHTTPResponse(statusCode: 206, headers: headers, body: slice)
            }

            headers["Content-Type"] = mimeType
            return LoopbackHTTPResponse(statusCode: 200, headers: headers, body: data)
        } catch let error as LocalImageError {
            let statusCode: Int = switch error {
            case .pathTraversalBlocked: 403
            case .fileNotFound: 404
            case .invalidScope, .invalidPath: 400
            case .readFailed: 500
            }
            var headers = baseHeaders
            headers["Content-Type"] = "application/json; charset=utf-8"
            let body = (try? JSONSerialization.data(withJSONObject: ["error": error.localizedDescription])) ?? Data()
            return LoopbackHTTPResponse(statusCode: statusCode, headers: headers, body: body)
        } catch {
            var headers = baseHeaders
            headers["Content-Type"] = "application/json; charset=utf-8"
            let body = (try? JSONSerialization.data(withJSONObject: ["error": error.localizedDescription])) ?? Data()
            return LoopbackHTTPResponse(statusCode: 500, headers: headers, body: body)
        }
    }
}
