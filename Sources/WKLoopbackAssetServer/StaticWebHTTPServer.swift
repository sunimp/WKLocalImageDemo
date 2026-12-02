//
//  StaticWebHTTPServer.swift
//  LoopbackHTTPServer
//
//  Created by Sun on 2026/12/2.
//

import Foundation
import WKLocalAssetCore

/// 在独立 Loopback 端口托管 React H5 构建产物（`WebDist/`），
/// 让 WKWebView 运行在真实 `http://127.0.0.1:<webPort>` 源下，
/// 从而与 `app-local://`（方案 1）和 `http://127.0.0.1:<imagePort>`（方案 3）形成真实跨源环境。
public final class StaticWebHTTPServer: @unchecked Sendable {
    private let server: LoopbackHTTPServer

    public init(webRootDirectory: URL) {
        self.server = LoopbackHTTPServer { request in
            guard request.method == "GET" || request.method == "HEAD" else {
                return LoopbackHTTPResponse(statusCode: 405)
            }

            let rawPath = request.path == "/"
                ? "index.html"
                : request.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            do {
                let fileURL = try SafePathResolver.resolve(relativePath: rawPath, inside: webRootDirectory)
                if FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)),
                   let data = try? Data(contentsOf: fileURL) {
                    return LoopbackHTTPResponse(
                        statusCode: 200,
                        headers: [
                            "Content-Type": MIMETypeResolver.mimeType(for: fileURL),
                            "Cache-Control": "no-store",
                        ],
                        body: data
                    )
                }

                // SPA fallback 到 index.html
                let indexURL = webRootDirectory.appending(path: "index.html", directoryHint: .notDirectory)
                if let indexData = try? Data(contentsOf: indexURL) {
                    return LoopbackHTTPResponse(
                        statusCode: 200,
                        headers: [
                            "Content-Type": "text/html; charset=utf-8",
                            "Cache-Control": "no-store",
                        ],
                        body: indexData
                    )
                }

                return LoopbackHTTPResponse(
                    statusCode: 404,
                    headers: ["Content-Type": "text/plain; charset=utf-8"],
                    body: Data("WebDist/index.html not found".utf8)
                )
            } catch {
                return LoopbackHTTPResponse(
                    statusCode: 403,
                    headers: ["Content-Type": "text/plain; charset=utf-8"],
                    body: Data("Forbidden".utf8)
                )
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
