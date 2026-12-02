//
//  LoopbackHTTPServer.swift
//  WKLoopbackAssetServer
//
//  Created by Sun on 2026/12/2.
//

import Foundation
import Network
import os

/// 轻量级 HTTP 请求结构（支持 GET / POST Body / HEAD / OPTIONS）。
public struct LoopbackHTTPRequest: Sendable {
    public let method: String
    public let path: String
    public let queryItems: [String: String]
    public let headers: [String: String]
    public let body: Data

    public func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }
}

/// 轻量级 HTTP 响应结构。
public struct LoopbackHTTPResponse: Sendable {
    public let statusCode: Int
    public let reasonPhrase: String
    public let headers: [String: String]
    public let body: Data

    public init(
        statusCode: Int,
        reasonPhrase: String? = nil,
        headers: [String: String] = [:],
        body: Data = Data()
    ) {
        self.statusCode = statusCode
        self.reasonPhrase = reasonPhrase ?? Self.defaultReason(for: statusCode)
        self.headers = headers
        self.body = body
    }

    public func serialize(includeBody: Bool = true) -> Data {
        var finalHeaders = headers
        if finalHeaders["Content-Length"] == nil {
            finalHeaders["Content-Length"] = String(body.count)
        }
        finalHeaders["Connection"] = "close"

        var head = "HTTP/1.1 \(statusCode) \(reasonPhrase)\r\n"
        for (key, value) in finalHeaders.sorted(by: { $0.key < $1.key }) {
            head += "\(key): \(value)\r\n"
        }
        head += "\r\n"

        var output = Data(head.utf8)
        if includeBody, !body.isEmpty {
            output.append(body)
        }
        return output
    }

    private static func defaultReason(for code: Int) -> String {
        switch code {
        case 200: "OK"
        case 204: "No Content"
        case 206: "Partial Content"
        case 304: "Not Modified"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        default: "Internal Server Error"
        }
    }
}

/// 基于 Apple `Network.framework` (`NWListener`) + `OSAllocatedUnfairLock` 的纯 Loopback（127.0.0.1）HTTP/1.1 服务。
/// 零第三方依赖，天然豁免 WKWebView 在 `https://` Secure Context 下的 Mixed Content 拦截。
public final class LoopbackHTTPServer: Sendable {
    public typealias RequestHandler = @Sendable (LoopbackHTTPRequest) async -> LoopbackHTTPResponse

    private struct State: @unchecked Sendable {
        var listener: NWListener?
        var port: UInt16?
    }

    private let queue = DispatchQueue(label: "com.sunimp.wklocalasset.loopback-http", qos: .userInitiated)
    private let handler: RequestHandler
    private let tlsIdentity: LoopbackTLSIdentity?
    private let state = OSAllocatedUnfairLock(initialState: State())

    public init(
        tlsIdentity: LoopbackTLSIdentity? = nil,
        handler: @escaping RequestHandler
    ) {
        self.tlsIdentity = tlsIdentity
        self.handler = handler
    }

    deinit {
        stop()
    }

    public var port: UInt16? {
        state.withLock { $0.port }
    }

    public var scheme: String {
        tlsIdentity == nil ? "http" : "https"
    }

    public var baseURLString: String? {
        port.map { "\(scheme)://127.0.0.1:\($0)" }
    }

    public var isRunning: Bool {
        state.withLock { $0.listener != nil && $0.port != nil }
    }

    /// 启动并监听 `127.0.0.1` 的随机可用端口，返回实际绑定端口。
    @discardableResult
    public func start() async throws -> UInt16 {
        if let existing = port, isRunning {
            return existing
        }
        stop()

        let parameters: NWParameters
        if let tlsIdentity {
            parameters = tlsIdentity.makeTLSParameters()
        } else {
            parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
        }
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host("127.0.0.1"),
            port: .any
        )

        let newListener = try NWListener(using: parameters)
        state.withLock { $0.listener = newListener }

        return try await withCheckedThrowingContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)

            newListener.stateUpdateHandler = { [weak self] listenerState in
                switch listenerState {
                case .ready:
                    if let portValue = newListener.port?.rawValue {
                        self?.state.withLock { $0.port = portValue }
                        let shouldResume = resumed.withLock { already -> Bool in
                            if already {
                                return false
                            }
                            already = true
                            return true
                        }
                        if shouldResume {
                            continuation.resume(returning: portValue)
                        }
                    }
                case let .failed(error):
                    self?.stop()
                    let shouldResume = resumed.withLock { already -> Bool in
                        if already {
                            return false
                        }
                        already = true
                        return true
                    }
                    if shouldResume {
                        continuation.resume(throwing: error)
                    }
                case .cancelled:
                    let shouldResume = resumed.withLock { already -> Bool in
                        if already {
                            return false
                        }
                        already = true
                        return true
                    }
                    if shouldResume {
                        continuation.resume(throwing: CancellationError())
                    }
                default:
                    break
                }
            }

            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }

            newListener.start(queue: queue)
        }
    }

    public func stop() {
        let toCancel: NWListener? = state.withLock { current in
            let old = current.listener
            current.listener = nil
            current.port = nil
            return old
        }
        toCancel?.cancel()
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveBytes(on: connection, buffer: Data())
    }

    private func receiveBytes(on connection: NWConnection, buffer: Data) {
        connection
            .receive(minimumIncompleteLength: 1, maximumLength: 32 * 1024) { [weak self] data, _, isComplete, error in
                guard let self else {
                    connection.cancel()
                    return
                }

                if error != nil {
                    connection.cancel()
                    return
                }

                var accumulated = buffer
                if let data {
                    accumulated.append(data)
                }

                let separator = Data("\r\n\r\n".utf8)
                if let range = accumulated.range(of: separator) {
                    let headerData = accumulated.subdata(in: 0..<range.lowerBound)
                    let bodyStart = range.upperBound
                    let expectedLength = Self.parseContentLength(from: headerData)
                    let currentBodyLength = accumulated.count - bodyStart

                    if currentBodyLength >= expectedLength || isComplete || accumulated.count >= 4 * 1024 * 1024 {
                        self.processRawRequest(accumulated, on: connection)
                    } else {
                        self.receiveBytes(on: connection, buffer: accumulated)
                    }
                } else if isComplete || accumulated.count >= 64 * 1024 {
                    self.processRawRequest(accumulated, on: connection)
                } else {
                    self.receiveBytes(on: connection, buffer: accumulated)
                }
            }
    }

    private func processRawRequest(_ rawData: Data, on connection: NWConnection) {
        guard let request = Self.parseRequest(rawData) else {
            let bad = LoopbackHTTPResponse(
                statusCode: 400,
                headers: ["Content-Type": "text/plain; charset=utf-8"],
                body: Data("Bad Request".utf8)
            )
            sendAndClose(bad.serialize(), on: connection)
            return
        }

        let handler = self.handler
        Task.detached(priority: .userInitiated) {
            let response = await handler(request)
            let includeBody = request.method != "HEAD" && response.statusCode != 304 && response.statusCode != 204
            self.sendAndClose(response.serialize(includeBody: includeBody), on: connection)
        }
    }

    private func sendAndClose(_ bytes: Data, on connection: NWConnection) {
        connection.send(content: bytes, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static func parseContentLength(from headerData: Data) -> Int {
        guard let text = String(data: headerData, encoding: .utf8) else { return 0 }
        for line in text.components(separatedBy: "\r\n").dropFirst() {
            guard let colonIndex = line.firstIndex(of: ":") else { continue }
            let key = line[..<colonIndex].trimmingCharacters(in: .whitespaces).lowercased()
            if key == "content-length" {
                let val = line[line.index(after: colonIndex)...].trimmingCharacters(in: .whitespaces)
                return Int(val) ?? 0
            }
        }
        return 0
    }

    private static func parseRequest(_ data: Data) -> LoopbackHTTPRequest? {
        let separator = Data("\r\n\r\n".utf8)
        guard let sepRange = data.range(of: separator) else { return nil }

        let headerData = data.subdata(in: 0..<sepRange.lowerBound)
        let bodyData = data.subdata(in: sepRange.upperBound..<data.count)
        guard let headerPart = String(data: headerData, encoding: .utf8) else { return nil }

        let lines = headerPart.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])

        let components = URLComponents(string: "http://127.0.0.1\(rawTarget)")
        let path = components?.path ?? rawTarget
        var queryItems: [String: String] = [:]
        for item in components?.queryItems ?? [] {
            queryItems[item.name] = item.value ?? ""
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colonIndex = line.firstIndex(of: ":") else { continue }
            let key = line[..<colonIndex].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colonIndex)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        return LoopbackHTTPRequest(
            method: method,
            path: path,
            queryItems: queryItems,
            headers: headers,
            body: bodyData
        )
    }
}
