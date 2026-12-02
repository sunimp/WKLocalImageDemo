//
//  DemoLoopbackRoutes.swift
//  DemoKit
//
//  Created by Sun on 2026/12/2.
//

import Foundation
import UIKit
import WKLocalAssetKit

/// Demo 专属的 `WKLoopbackRoutePlugin` 扩展路由：
/// - `GET /api/images`（返回 Bundle / Sandbox 图片清单）
/// - `GET /api/device-info`（离线设备状态 JSON）
/// - `POST /api/echo`（演示 POST JSON Body 读取回显）
/// - `GET /generate/qr?text=...&size=220`（CoreImage 实时二维码 PNG）
/// - `GET /media/demo-chord.wav`（Range 206 分片音频流）
public final class DemoLoopbackRoutesPlugin: WKLoopbackRoutePlugin {
    private let repository: LocalImageRepository
    private let demoAudioData: Data

    public init(repository: LocalImageRepository) {
        self.repository = repository
        self.demoAudioData = MediaAndTransformService.makeDemoChordWAV()
    }

    public func handle(
        request: LoopbackHTTPRequest,
        corsHeaders: [String: String]
    ) async -> LoopbackHTTPResponse? {
        switch (request.method, request.path) {
        case ("GET", "/api/images"):
            let encoded = repository.listImages().map { item -> [String: Any] in
                [
                    "id": item.id,
                    "scope": item.scope.rawValue,
                    "scopeDisplayName": item.scope.displayName,
                    "relativePath": item.relativePath,
                    "fileName": item.fileName,
                    "mimeType": item.mimeType,
                    "byteSize": item.byteSize,
                    "note": item.note,
                ]
            }
            var headers = corsHeaders
            headers["Content-Type"] = "application/json; charset=utf-8"
            headers["Cache-Control"] = "no-store"
            let body = (try? JSONSerialization.data(withJSONObject: ["items": encoded])) ?? Data()
            return LoopbackHTTPResponse(statusCode: 200, headers: headers, body: body)

        case ("GET", "/api/device-info"):
            let (model, sysName, sysVer) = await MainActor.run {
                (UIDevice.current.model, UIDevice.current.systemName, UIDevice.current.systemVersion)
            }
            let info: [String: Any] = [
                "source": "Native Loopback HTTP Server (127.0.0.1)",
                "deviceModel": model,
                "systemName": sysName,
                "systemVersion": sysVer,
                "processorCount": ProcessInfo.processInfo.processorCount,
                "physicalMemoryMB": Int(ProcessInfo.processInfo.physicalMemory / 1_048_576),
                "localImageCount": repository.listImages().count,
                "timestamp": Date.now.formatted(.iso8601),
            ]
            var headers = corsHeaders
            headers["Content-Type"] = "application/json; charset=utf-8"
            headers["Cache-Control"] = "no-store"
            let body = (try? JSONSerialization.data(withJSONObject: info, options: [.sortedKeys])) ?? Data()
            return LoopbackHTTPResponse(statusCode: 200, headers: headers, body: body)

        case ("POST", "/api/echo"):
            let parsedJSON = try? JSONSerialization.jsonObject(with: request.body)
            let reply: [String: Any] = [
                "ok": true,
                "receivedBytes": request.body.count,
                "receivedContentType": request.header("content-type") ?? "none",
                "echo": parsedJSON ?? String(data: request.body, encoding: .utf8) ?? "",
                "handledBy": "LocalAssetHTTPServer (POST Body)",
                "timestamp": Date.now.formatted(.iso8601),
            ]
            var headers = corsHeaders
            headers["Content-Type"] = "application/json; charset=utf-8"
            headers["Cache-Control"] = "no-store"
            let body = (try? JSONSerialization.data(withJSONObject: reply, options: [.sortedKeys])) ?? Data()
            return LoopbackHTTPResponse(statusCode: 200, headers: headers, body: body)

        case ("GET", "/generate/qr"):
            let text = request.queryItems["text"] ?? "https://github.com/sunimp/WKLocalImageDemo"
            let size = request.queryItems["size"].flatMap(Int.init) ?? 240
            guard let pngData = MediaAndTransformService.generateQRCodePNG(text: text, pixelSize: size) else {
                var headers = corsHeaders
                headers["Content-Type"] = "application/json; charset=utf-8"
                return LoopbackHTTPResponse(
                    statusCode: 500,
                    headers: headers,
                    body: Data(#"{"error":"生成二维码失败"}"#.utf8)
                )
            }
            var headers = corsHeaders
            headers["Content-Type"] = "image/png"
            headers["Cache-Control"] = "no-store"
            headers["X-Image-Transform"] = "coreimage-qr-\(size)px"
            return LoopbackHTTPResponse(statusCode: 200, headers: headers, body: pngData)

        case ("GET", "/media/demo-chord.wav"), ("HEAD", "/media/demo-chord.wav"):
            var headers = corsHeaders
            headers["Content-Type"] = "audio/wav"
            headers["Accept-Ranges"] = "bytes"
            headers["X-Resolved-File"] = "demo-chord.wav"

            if let rangeHeader = request.header("range"),
               let spec = ByteRangeSpec.parse(rangeHeader, totalLength: demoAudioData.count) {
                let slice = demoAudioData.subdata(in: spec.start..<(spec.end + 1))
                headers["Content-Range"] = "bytes \(spec.start)-\(spec.end)/\(demoAudioData.count)"
                return LoopbackHTTPResponse(statusCode: 206, headers: headers, body: slice)
            }
            return LoopbackHTTPResponse(statusCode: 200, headers: headers, body: demoAudioData)

        default:
            return nil
        }
    }
}
