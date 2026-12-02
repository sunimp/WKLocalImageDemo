//
//  DemoSchemeRoutes.swift
//  DemoKit
//
//  Created by Sun on 2026/12/2.
//

import Foundation
import UIKit
import WKLocalAssetKit

/// Demo 专属的 `WKSchemeRoutePlugin` 扩展路由，用于演示 `WKURLSchemeHandler` 进阶能力：
/// - `app-local://generate/qr?text=...&size=220`（CoreImage 实时二维码）
/// - `app-local://media/demo-chord.wav`（Range 206 分片音频流）
/// - `app-local://api/device-info`（GET 离线 JSON API）
/// - `app-local://api/echo`（POST httpBody 回显 API）
/// - `app-local://stream/slow/<scope>/<path>`（慢速分块流式输出 + stop: 取消保护）
@MainActor
public final class DemoSchemeRoutesPlugin: WKSchemeRoutePlugin {
    private let repository: LocalImageRepository
    private let demoAudioData: Data

    public init(repository: LocalImageRepository) {
        self.repository = repository
        self.demoAudioData = MediaAndTransformService.makeDemoChordWAV()
    }

    public func handle(context: WKSchemeRouteContext) -> Bool {
        switch context.host {
        case "generate":
            handleGenerate(context)
            return true
        case "media":
            handleMedia(context)
            return true
        case "api":
            handleAPI(context)
            return true
        case "stream":
            handleSlowStream(context)
            return true
        default:
            return false
        }
    }

    private func handleGenerate(_ context: WKSchemeRouteContext) {
        let route = context.url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard route == "qr" else {
            Self.finishError(context, statusCode: 404, message: "未知动态生成路由: \(route)")
            return
        }

        let text = context.query["text"] ?? "https://github.com/sunimp/WKLocalImageDemo"
        let size = context.query["size"].flatMap(Int.init) ?? 260

        Task { @MainActor in
            let pngData = await Task.detached(priority: .userInitiated) {
                MediaAndTransformService.generateQRCodePNG(text: text, pixelSize: size)
            }.value

            guard let pngData else {
                Self.finishError(context, statusCode: 500, message: "生成二维码失败")
                return
            }

            context.finish(
                statusCode: 200,
                headers: [
                    "Content-Type": "image/png",
                    "Cache-Control": "no-store",
                    "X-Image-Transform": "coreimage-qr-\(size)px",
                ],
                body: pngData
            )
        }
    }

    private func handleMedia(_ context: WKSchemeRouteContext) {
        let fileName = context.url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard fileName == "demo-chord.wav" else {
            Self.finishError(context, statusCode: 404, message: "未找到媒体资源: \(fileName)")
            return
        }

        var headers: [String: String] = [
            "Content-Type": "audio/wav",
            "Accept-Ranges": "bytes",
            "X-Resolved-File": fileName,
        ]

        if let rangeHeader = context.request.value(forHTTPHeaderField: "Range"),
           let spec = ByteRangeSpec.parse(rangeHeader, totalLength: demoAudioData.count) {
            let slice = demoAudioData.subdata(in: spec.start..<(spec.end + 1))
            headers["Content-Range"] = "bytes \(spec.start)-\(spec.end)/\(demoAudioData.count)"
            context.finish(statusCode: 206, headers: headers, body: slice)
        } else {
            context.finish(statusCode: 200, headers: headers, body: demoAudioData)
        }
    }

    private func handleAPI(_ context: WKSchemeRouteContext) {
        let route = context.url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let headers = [
            "Content-Type": "application/json; charset=utf-8",
            "Cache-Control": "no-store",
        ]

        switch (context.method, route) {
        case ("GET", "images"):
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
            let body = (try? JSONSerialization.data(withJSONObject: ["items": encoded])) ?? Data()
            context.finish(statusCode: 200, headers: headers, body: body)

        case ("GET", "device-info"):
            let info: [String: Any] = [
                "source": "Native WKURLSchemeHandler Offline API",
                "deviceModel": UIDevice.current.model,
                "systemName": UIDevice.current.systemName,
                "systemVersion": UIDevice.current.systemVersion,
                "processorCount": ProcessInfo.processInfo.processorCount,
                "physicalMemoryMB": Int(ProcessInfo.processInfo.physicalMemory / 1_048_576),
                "localImageCount": repository.listImages().count,
                "timestamp": Date.now.formatted(.iso8601),
            ]
            let body = (try? JSONSerialization.data(withJSONObject: info, options: [.sortedKeys])) ?? Data()
            context.finish(statusCode: 200, headers: headers, body: body)

        case ("POST", "echo"):
            let rawBody = context.request.httpBody ?? Data()
            let parsedJSON = try? JSONSerialization.jsonObject(with: rawBody)
            let reply: [String: Any] = [
                "ok": true,
                "receivedBytes": rawBody.count,
                "receivedContentType": context.request.value(forHTTPHeaderField: "Content-Type") ?? "none",
                "echo": parsedJSON ?? String(data: rawBody, encoding: .utf8) ?? "",
                "handledBy": "WKURLSchemeHandler (POST httpBody)",
                "timestamp": Date.now.formatted(.iso8601),
            ]
            let body = (try? JSONSerialization.data(withJSONObject: reply, options: [.sortedKeys])) ?? Data()
            context.finish(statusCode: 200, headers: headers, body: body)

        default:
            Self.finishError(context, statusCode: 404, message: "未匹配的 API 路由: \(context.method) /\(route)")
        }
    }

    private func handleSlowStream(_ context: WKSchemeRouteContext) {
        let trimmed = context.url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let parts = trimmed.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0] == "slow",
              let scope = ImageSourceScope(rawValue: String(parts[1])) else {
            Self.finishError(context, statusCode: 400, message: "路径应为 /slow/<scope>/<file>")
            return
        }

        let relativePath = String(parts[2])
        let chunkCount = max(2, min(context.query["chunks"].flatMap(Int.init) ?? 8, 20))
        let intervalMs = max(50, min(context.query["intervalMs"].flatMap(Int.init) ?? 200, 1000))
        let repository = self.repository

        context.startStreaming { writer in
            let payload: LocalImagePayload
            do {
                payload = try await Task.detached(priority: .userInitiated) {
                    try repository.loadImage(scope: scope, relativePath: relativePath)
                }.value
            } catch {
                Self.finishError(context, statusCode: 404, message: error.localizedDescription)
                return
            }

            var headers = context.corsPolicy.responseHeaders(forRequestOrigin: context.origin)
            headers["Content-Type"] = payload.mimeType
            headers["Content-Length"] = String(payload.data.count)
            headers["Cache-Control"] = "no-store"
            headers["X-Bridge-Strategy"] = "WKURLSchemeHandler"
            headers["X-Image-Transform"] = "chunked-stream-\(chunkCount)x\(intervalMs)ms"

            guard writer.sendResponse(url: context.url, statusCode: 200, headers: headers) else { return }

            let total = payload.data.count
            let chunkSize = max(1, (total + chunkCount - 1) / chunkCount)
            var offset = 0

            while offset < total {
                try? await Task.sleep(for: .milliseconds(intervalMs))
                if Task.isCancelled || !writer.isActive {
                    return
                }
                let nextEnd = min(offset + chunkSize, total)
                guard writer.sendChunk(payload.data.subdata(in: offset..<nextEnd)) else { return }
                offset = nextEnd
            }

            writer.finish()
        }
    }

    private static func finishError(_ context: WKSchemeRouteContext, statusCode: Int, message: String) {
        let body = (try? JSONSerialization.data(withJSONObject: ["error": message])) ?? Data()
        context.finish(
            statusCode: statusCode,
            headers: ["Content-Type": "application/json; charset=utf-8"],
            body: body
        )
    }
}
