//
//  LocalImageHTTPServer.swift
//  LoopbackHTTPServer
//
//  Created by Sun on 2026/12/2.
//

import Foundation
import WKLocalAssetCore

/// 方案 3：专用于本地图片读取的 Loopback HTTP 服务。
///
/// 路由：`GET /images/<scope>/<relativePath>`
/// 鉴权：支持 `Authorization: Bearer <token>`（会触发标准 CORS Preflight）或 `?token=<token>`（简单请求）。
/// CORS：统一走 `CORSPolicy`，处理 `OPTIONS` 预检并回显白名单 Origin。
public final class LocalImageHTTPServer: @unchecked Sendable {
    public let authToken: String
    private let server: LoopbackHTTPServer

    public init(
        repository: LocalImageRepository,
        corsPolicy: CORSPolicy = CORSPolicy(),
        authToken: String = UUID().uuidString.replacingOccurrences(of: "-", with: "")
    ) {
        self.authToken = authToken
        let token = authToken

        self.server = LoopbackHTTPServer { request in
            let origin = request.header("origin")

            // CORS Preflight 请求不携带鉴权头，必须直接放行并回显 Allow-Headers。
            if request.method == "OPTIONS" {
                var headers = corsPolicy.responseHeaders(
                    forRequestOrigin: origin,
                    requestedHeaders: request.header("access-control-request-headers"),
                    isPreflight: true
                )
                headers["X-Bridge-Strategy"] = "LoopbackHTTPServer"
                return LoopbackHTTPResponse(statusCode: 204, headers: headers)
            }

            guard request.method == "GET" || request.method == "HEAD" else {
                var headers = corsPolicy.responseHeaders(forRequestOrigin: origin)
                headers["Content-Type"] = "application/json; charset=utf-8"
                return LoopbackHTTPResponse(
                    statusCode: 405,
                    headers: headers,
                    body: Data(#"{"error":"Method Not Allowed"}"#.utf8)
                )
            }

            // 健康检查接口（供前台恢复检测用）
            if request.path == "/health" {
                var headers = corsPolicy.responseHeaders(forRequestOrigin: origin)
                headers["Content-Type"] = "application/json; charset=utf-8"
                return LoopbackHTTPResponse(
                    statusCode: 200,
                    headers: headers,
                    body: Data(#"{"ok":true}"#.utf8)
                )
            }

            // 校验一次性 Token，防止同机其他进程越权读取沙盒图片。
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
                var headers = corsPolicy.responseHeaders(forRequestOrigin: origin)
                headers["Content-Type"] = "application/json; charset=utf-8"
                headers["X-Bridge-Strategy"] = "LoopbackHTTPServer"
                return LoopbackHTTPResponse(
                    statusCode: 401,
                    headers: headers,
                    body: Data(#"{"error":"Missing or invalid loopback token"}"#.utf8)
                )
            }

            // 解析路径：/images/<scope>/<relativePath...>
            let trimmed = request.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let segments = trimmed.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false)
            guard segments.count == 3,
                  segments[0] == "images",
                  let scope = ImageSourceScope(rawValue: String(segments[1])) else {
                var headers = corsPolicy.responseHeaders(forRequestOrigin: origin)
                headers["Content-Type"] = "application/json; charset=utf-8"
                return LoopbackHTTPResponse(
                    statusCode: 400,
                    headers: headers,
                    body: Data(#"{"error":"Expected /images/<scope>/<relativePath>"}"#.utf8)
                )
            }

            let relativePath = String(segments[2])
            do {
                let payload = try repository.loadImage(scope: scope, relativePath: relativePath)
                var headers = corsPolicy.responseHeaders(forRequestOrigin: origin)
                headers["Content-Type"] = payload.mimeType
                headers["Cache-Control"] = "no-store"
                headers["X-Bridge-Strategy"] = "LoopbackHTTPServer"
                headers["X-Image-Scope"] = scope.rawValue
                headers["X-Resolved-File"] = payload.fileURL.lastPathComponent
                headers["X-Auth-Mode"] = authMode
                return LoopbackHTTPResponse(
                    statusCode: 200,
                    headers: headers,
                    body: payload.data
                )
            } catch let error as LocalImageError {
                let statusCode: Int = switch error {
                case .pathTraversalBlocked: 403
                case .fileNotFound: 404
                case .invalidScope, .invalidPath: 400
                case .readFailed: 500
                }
                var headers = corsPolicy.responseHeaders(forRequestOrigin: origin)
                headers["Content-Type"] = "application/json; charset=utf-8"
                headers["X-Bridge-Strategy"] = "LoopbackHTTPServer"
                let body = (try? JSONSerialization.data(withJSONObject: ["error": error.localizedDescription])) ??
                    Data()
                return LoopbackHTTPResponse(statusCode: statusCode, headers: headers, body: body)
            } catch {
                var headers = corsPolicy.responseHeaders(forRequestOrigin: origin)
                headers["Content-Type"] = "application/json; charset=utf-8"
                let body = (try? JSONSerialization.data(withJSONObject: ["error": error.localizedDescription])) ??
                    Data()
                return LoopbackHTTPResponse(statusCode: 500, headers: headers, body: body)
            }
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
}
