//
//  WKLocalAssetKitTests.swift
//  WKLocalAssetKitTests
//
//  Created by Sun on 2026/12/2.
//

import Foundation
import Testing
import WKLocalAssetCore
import WKLoopbackAssetServer

@Suite("WKLocalAssetKit Core & Loopback Tests")
struct WKLocalAssetKitTests {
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
        let policy = CORSPolicy(allowedOrigins: ["https://sunimp.github.io"])

        let allowed = policy.responseHeaders(
            forRequestOrigin: "https://sunimp.github.io",
            requestedHeaders: "Authorization, X-Demo-Request-Id, Range",
            isPreflight: true
        )
        #expect(allowed["Access-Control-Allow-Origin"] == "https://sunimp.github.io")
        #expect(allowed["Access-Control-Allow-Methods"]?.contains("OPTIONS") == true)
        #expect(allowed["Access-Control-Allow-Headers"] == "Authorization, X-Demo-Request-Id, Range")

        let blocked = policy.responseHeaders(forRequestOrigin: "https://evil.example.com")
        #expect(blocked["Access-Control-Allow-Origin"] == nil)
        #expect(blocked["Vary"] == "Origin")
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
        let qr = try #require(
            MediaAndTransformService.generateQRCodePNG(
                text: "https://github.com/sunimp/WKLocalImageDemo",
                pixelSize: 220
            )
        )
        #expect(qr.starts(with: [0x89, 0x50, 0x4e, 0x47]))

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

    @Test("LocalAssetHTTPServer 真实 Loopback GET / OPTIONS / 401 / ETag 304 / Range 206")
    func loopbackServerIntegration() async throws {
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
        let qrPNG = try #require(MediaAndTransformService.generateQRCodePNG(text: "unit-test", pixelSize: 160))
        _ = try repo.saveSandboxImage(data: qrPNG, fileName: "unit-test.png", scope: .sandboxDocuments)

        let allowedOrigin = "https://sunimp.github.io"
        let server = LocalAssetHTTPServer(
            repository: repo,
            corsPolicy: CORSPolicy(allowedOrigins: [allowedOrigin]),
            authToken: "secret-token-123"
        )
        let port = try await server.start()
        defer { server.stop() }

        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.urlCache = nil
        let session = URLSession(configuration: sessionConfig)
        let imageURL = try #require(URL(string: "http://127.0.0.1:\(port)/images/sandbox-documents/unit-test.png"))

        // 1. OPTIONS Preflight 204
        var optReq = URLRequest(url: imageURL)
        optReq.httpMethod = "OPTIONS"
        optReq.setValue(allowedOrigin, forHTTPHeaderField: "Origin")
        optReq.setValue("Authorization", forHTTPHeaderField: "Access-Control-Request-Headers")
        let (_, optResp) = try await session.data(for: optReq)
        let optHTTP = try #require(optResp as? HTTPURLResponse)
        #expect(optHTTP.statusCode == 204)
        #expect(optHTTP.value(forHTTPHeaderField: "Access-Control-Allow-Origin") == allowedOrigin)

        // 2. 无 Token -> 401
        var unauthReq = URLRequest(url: imageURL)
        unauthReq.setValue(allowedOrigin, forHTTPHeaderField: "Origin")
        let (_, unauthResp) = try await session.data(for: unauthReq)
        #expect((unauthResp as? HTTPURLResponse)?.statusCode == 401)

        // 3. Bearer Token -> 200 + ETag
        var okReq = URLRequest(url: imageURL)
        okReq.setValue(allowedOrigin, forHTTPHeaderField: "Origin")
        okReq.setValue("Bearer secret-token-123", forHTTPHeaderField: "Authorization")
        let (body, okResp) = try await session.data(for: okReq)
        let okHTTP = try #require(okResp as? HTTPURLResponse)
        #expect(okHTTP.statusCode == 200)
        #expect(body == qrPNG)
        let etag = try #require(okHTTP.value(forHTTPHeaderField: "ETag"))

        // 4. If-None-Match -> 304 Not Modified
        var cachedReq = okReq
        cachedReq.setValue(etag, forHTTPHeaderField: "If-None-Match")
        let (cachedBody, cachedResp) = try await session.data(for: cachedReq)
        #expect((cachedResp as? HTTPURLResponse)?.statusCode == 304)
        #expect(cachedBody.isEmpty)

        // 5. Range -> 206 Partial Content
        var rangeReq = okReq
        rangeReq.setValue("bytes=0-15", forHTTPHeaderField: "Range")
        let (slice, rangeResp) = try await session.data(for: rangeReq)
        let rangeHTTP = try #require(rangeResp as? HTTPURLResponse)
        #expect(rangeHTTP.statusCode == 206)
        #expect(slice.count == 16)
        #expect(rangeHTTP.value(forHTTPHeaderField: "Content-Range") == "bytes 0-15/\(qrPNG.count)")
    }
}
