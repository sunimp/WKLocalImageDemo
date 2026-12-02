//
//  CORSPolicy.swift
//  LocalImageCore
//
//  Created by Sun on 2026/12/2.
//

import Foundation

/// WKWebView 跨源 fetch 的统一 CORS 策略，供 SchemeHandler 与 Loopback HTTP Server 复用。
public struct CORSPolicy: Sendable, Equatable {
    /// 允许的 Origin 列表；为空表示通配 `*`。
    public let allowedOrigins: Set<String>
    public let allowedMethods: [String]
    public let allowedHeaders: [String]
    public let exposedHeaders: [String]
    public let maxAgeSeconds: Int

    public init(
        allowedOrigins: Set<String> = [],
        allowedMethods: [String] = ["GET", "POST", "HEAD", "OPTIONS"],
        allowedHeaders: [String] = [
            "Authorization",
            "Content-Type",
            "If-None-Match",
            "Range",
            "X-Demo-Request-Id",
            "X-Demo-Token",
            "X-Requested-With",
        ],
        exposedHeaders: [String] = [
            "Accept-Ranges",
            "Content-Length",
            "Content-Range",
            "Content-Type",
            "ETag",
            "X-Auth-Mode",
            "X-Bridge-Strategy",
            "X-CORS-Echo-Origin",
            "X-Image-Scope",
            "X-Image-Transform",
            "X-Original-Size",
            "X-Resolved-File",
        ],
        maxAgeSeconds: Int = 600
    ) {
        self.allowedOrigins = allowedOrigins
        self.allowedMethods = allowedMethods
        self.allowedHeaders = allowedHeaders
        self.exposedHeaders = exposedHeaders
        self.maxAgeSeconds = maxAgeSeconds
    }

    /// 根据请求头的 `Origin` 生成本次响应的 CORS 头。
    public func responseHeaders(
        forRequestOrigin origin: String?,
        requestedHeaders: String? = nil,
        isPreflight: Bool = false
    ) -> [String: String] {
        var headers: [String: String] = [:]

        let allowOriginValue: String
        if allowedOrigins.isEmpty {
            allowOriginValue = origin ?? "*"
        } else if let origin, allowedOrigins.contains(origin) {
            allowOriginValue = origin
        } else {
            // 非白名单 Origin 不回显 ACAO，让浏览器按标准 CORS 拦截。
            return ["Vary": "Origin"]
        }

        headers["Access-Control-Allow-Origin"] = allowOriginValue
        headers["Vary"] = "Origin, Access-Control-Request-Headers"
        headers["X-CORS-Echo-Origin"] = allowOriginValue

        if !exposedHeaders.isEmpty {
            headers["Access-Control-Expose-Headers"] = exposedHeaders.joined(separator: ", ")
        }

        if isPreflight {
            headers["Access-Control-Allow-Methods"] = allowedMethods.joined(separator: ", ")
            if let requestedHeaders, !requestedHeaders.trimmingCharacters(in: .whitespaces).isEmpty {
                headers["Access-Control-Allow-Headers"] = requestedHeaders
            } else {
                headers["Access-Control-Allow-Headers"] = allowedHeaders.joined(separator: ", ")
            }
            headers["Access-Control-Max-Age"] = String(maxAgeSeconds)
        }

        return headers
    }
}
