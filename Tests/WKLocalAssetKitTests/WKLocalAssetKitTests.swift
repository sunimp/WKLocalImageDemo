//
//  WKLocalAssetKitTests.swift
//  LocalImageBridgeKitTests
//
//  Created by Sun on 2026/12/2.
//

import Foundation
import Testing
import WKLocalAssetCore
import WKLoopbackAssetServer

@Suite("LocalImageBridgeKit Core & Loopback Tests")
struct LocalImageBridgeKitTests {
    @Test("SafePathResolver 允许合法相对路径并拦截路径穿越")
    func safePathResolution() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("safe-path-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let okURL = try SafePathResolver.resolve(relativePath: "nested/sample.png", inside: root)
        #expect(okURL.lastPathComponent == "sample.png")

        #expect(throws: LocalImageError.self) {
            _ = try SafePathResolver.resolve(relativePath: "../secret.txt", inside: root)
        }
        #expect(throws: LocalImageError.self) {
            _ = try SafePathResolver.resolve(relativePath: "%2e%2e/secret.txt", inside: root)
        }
        #expect(throws: LocalImageError.self) {
            _ = try SafePathResolver.resolve(relativePath: "a/../../etc/passwd", inside: root)
        }
    }

    @Test("MIMETypeResolver 正确识别常见图片格式")
    func mimeTypes() {
        #expect(MIMETypeResolver.mimeType(forPathExtension: "JPG") == "image/jpeg")
        #expect(MIMETypeResolver.mimeType(forPathExtension: "png") == "image/png")
        #expect(MIMETypeResolver.mimeType(forPathExtension: "webp") == "image/webp")
        #expect(MIMETypeResolver.mimeType(forPathExtension: "unknownext") == "application/octet-stream")
    }

    @Test("CORSPolicy 白名单命中、拒绝与 Preflight 头生成")
    func corsPolicyHeaders() {
        let policy = CORSPolicy(allowedOrigins: ["http://127.0.0.1:5173"])

        let allowed = policy.responseHeaders(
            forRequestOrigin: "http://127.0.0.1:5173",
            requestedHeaders: "Authorization, X-Demo-Request-Id",
            isPreflight: true
        )
        #expect(allowed["Access-Control-Allow-Origin"] == "http://127.0.0.1:5173")
        #expect(allowed["Access-Control-Allow-Methods"]?.contains("OPTIONS") == true)
        #expect(allowed["Access-Control-Allow-Headers"] == "Authorization, X-Demo-Request-Id")

        let blocked = policy.responseHeaders(forRequestOrigin: "https://evil.example.com")
        #expect(blocked["Access-Control-Allow-Origin"] == nil)
        #expect(blocked["Vary"] == "Origin")
    }

    @Test("LocalImageHTTPServer 真实 Loopback GET / OPTIONS / Token 鉴权与 CORS")
    func loopbackImageServerIntegration() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("loopback-test-\(UUID().uuidString)", isDirectory: true)
        let bundleDir = base.appendingPathComponent("bundle", isDirectory: true)
        let docsDir = base.appendingPathComponent("docs", isDirectory: true)
        let cachesDir = base.appendingPathComponent("caches", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let repo = LocalImageRepository(
            bundleDirectory: bundleDir,
            documentsDirectory: docsDir,
            cachesDirectory: cachesDir
        )
        let sampleBytes = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        _ = try repo.saveSandboxImage(data: sampleBytes, fileName: "unit-test.png", scope: .sandboxDocuments)

        let allowedOrigin = "http://127.0.0.1:54321"
        let server = LocalImageHTTPServer(
            repository: repo,
            corsPolicy: CORSPolicy(allowedOrigins: [allowedOrigin]),
            authToken: "secret-token-123"
        )
        let port = try await server.start()
        defer { server.stop() }

        let imageURL = try #require(URL(string: "http://127.0.0.1:\(port)/images/sandbox-documents/unit-test.png"))

        // 1. OPTIONS Preflight 放行并回显 CORS 头
        var optionsReq = URLRequest(url: imageURL)
        optionsReq.httpMethod = "OPTIONS"
        optionsReq.setValue(allowedOrigin, forHTTPHeaderField: "Origin")
        optionsReq.setValue("Authorization", forHTTPHeaderField: "Access-Control-Request-Headers")
        let (_, optResp) = try await URLSession.shared.data(for: optionsReq)
        let optHTTP = try #require(optResp as? HTTPURLResponse)
        #expect(optHTTP.statusCode == 204)
        #expect(optHTTP.value(forHTTPHeaderField: "Access-Control-Allow-Origin") == allowedOrigin)
        #expect(optHTTP.value(forHTTPHeaderField: "Access-Control-Allow-Headers") == "Authorization")

        // 2. 无 Token 返回 401
        var unauthReq = URLRequest(url: imageURL)
        unauthReq.setValue(allowedOrigin, forHTTPHeaderField: "Origin")
        let (_, unauthResp) = try await URLSession.shared.data(for: unauthReq)
        let unauthHTTP = try #require(unauthResp as? HTTPURLResponse)
        #expect(unauthHTTP.statusCode == 401)

        // 3. Bearer Token 成功返回图片与 CORS 头
        var authReq = URLRequest(url: imageURL)
        authReq.setValue(allowedOrigin, forHTTPHeaderField: "Origin")
        authReq.setValue("Bearer secret-token-123", forHTTPHeaderField: "Authorization")
        let (body, okResp) = try await URLSession.shared.data(for: authReq)
        let okHTTP = try #require(okResp as? HTTPURLResponse)
        #expect(okHTTP.statusCode == 200)
        #expect(body == sampleBytes)
        #expect(okHTTP.value(forHTTPHeaderField: "Content-Type") == "image/png")
        #expect(okHTTP.value(forHTTPHeaderField: "Access-Control-Allow-Origin") == allowedOrigin)
        #expect(okHTTP.value(forHTTPHeaderField: "X-Bridge-Strategy") == "LoopbackHTTPServer")
    }

    @Test("ByteRangeSpec 解析常规区间、开放尾部与后缀区间")
    func byteRangeParsing() {
        #expect(ByteRangeSpec.parse("bytes=0-1023", totalLength: 4096) == ByteRangeSpec(start: 0, end: 1023))
        #expect(ByteRangeSpec.parse("bytes=100-", totalLength: 500) == ByteRangeSpec(start: 100, end: 499))
        #expect(ByteRangeSpec.parse("bytes=-200", totalLength: 500) == ByteRangeSpec(start: 300, end: 499))
        #expect(ByteRangeSpec.parse("bytes=9999-10000", totalLength: 500) == nil)
    }

    @Test("MediaAndTransformService 二维码生成、WAV 合成、ImageIO 下采样与 ETag")
    func mediaAndTransformCapabilities() throws {
        let qr = try #require(MediaAndTransformService.generateQRCodePNG(
            text: "https://github.com/sunimp/WKLocalImageDemo",
            pixelSize: 220
        ))
        #expect(qr.starts(with: [0x89, 0x50, 0x4e, 0x47])) // PNG signature

        let downsampled = try #require(MediaAndTransformService.downsampleImage(data: qr, maxPixelSize: 80))
        #expect(!downsampled.data.isEmpty)

        let wav = MediaAndTransformService.makeDemoChordWAV()
        #expect(wav.starts(with: Array("RIFF".utf8)))
        #expect(wav.count > 44)

        let etag1 = MediaAndTransformService.computeETag(for: qr, variant: "orig")
        let etag2 = MediaAndTransformService.computeETag(for: qr, variant: "orig")
        let etag3 = MediaAndTransformService.computeETag(for: qr, variant: "w200")
        #expect(etag1 == etag2)
        #expect(etag1 != etag3)
    }
}
