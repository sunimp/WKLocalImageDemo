//
//  MediaAndTransformService.swift
//  LocalImageCore
//
//  Created by Sun on 2026/12/2.
//

import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// HTTP Range 解析结果（单区间 `bytes=start-end`）。
public struct ByteRangeSpec: Equatable, Sendable {
    public let start: Int
    public let end: Int

    public init(start: Int, end: Int) {
        self.start = start
        self.end = end
    }

    public var length: Int {
        end - start + 1
    }

    /// 解析 `Range: bytes=start-end` / `bytes=start-` / `bytes=-suffix`。
    public static func parse(_ header: String, totalLength: Int) -> ByteRangeSpec? {
        guard totalLength > 0 else { return nil }
        let trimmed = header.trimmingCharacters(in: .whitespaces)
        guard trimmed.lowercased().hasPrefix("bytes=") else { return nil }
        let rangePart = trimmed.dropFirst("bytes=".count)
        // 只处理首个区间
        guard let firstSpec = rangePart.split(separator: ",").first else { return nil }
        let parts = firstSpec.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }

        let startStr = parts[0].trimmingCharacters(in: .whitespaces)
        let endStr = parts[1].trimmingCharacters(in: .whitespaces)

        if startStr.isEmpty {
            // 后缀范围：bytes=-500
            guard let suffix = Int(endStr), suffix > 0 else { return nil }
            let start = max(0, totalLength - suffix)
            return ByteRangeSpec(start: start, end: totalLength - 1)
        }

        guard let start = Int(startStr), start >= 0, start < totalLength else { return nil }
        if endStr.isEmpty {
            return ByteRangeSpec(start: start, end: totalLength - 1)
        }

        guard let rawEnd = Int(endStr), rawEnd >= start else { return nil }
        return ByteRangeSpec(start: start, end: min(rawEnd, totalLength - 1))
    }
}

/// 供 `WKURLSchemeHandler` 复用的媒体与图像按需处理服务：
/// 1. ImageIO 下采样缩略图（省 WebContent 内存）
/// 2. CoreImage 实时二维码 PNG 生成
/// 3. 本地 PCM WAV 和弦音频生成（用于演示 Range 206 分片流式播放）
/// 4. 轻量级 ETag 计算
public enum MediaAndTransformService {
    /// 使用 ImageIO 按最大边长下采样并输出 JPEG/PNG，避免解码整张大图。
    public static func downsampleImage(
        data: Data,
        maxPixelSize: Int,
        quality: Double = 0.82
    ) -> (data: Data, mimeType: String)? {
        guard maxPixelSize >= 32,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }

        // 保留带透明通道图片的 PNG 格式，其余转 JPEG 以最大化压缩收益。
        let alpha = thumbnail.alphaInfo
        let hasAlpha = alpha == .first || alpha == .last || alpha == .premultipliedFirst || alpha == .premultipliedLast
        let utType = hasAlpha ? UTType.png : UTType.jpeg
        let mimeType = hasAlpha ? "image/png" : "image/jpeg"

        let outData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            outData as CFMutableData,
            utType.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }

        var props: [CFString: Any] = [:]
        if !hasAlpha {
            props[kCGImageDestinationLossyCompressionQuality] = min(max(quality, 0.2), 1.0)
        }
        CGImageDestinationAddImage(destination, thumbnail, props as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return (outData as Data, mimeType)
    }

    /// 用 CoreImage 实时合成高清晰度 PNG 二维码。
    public static func generateQRCodePNG(text: String, pixelSize: Int = 260) -> Data? {
        let content = text.isEmpty ? "https://developer.apple.com/documentation/webkit/wkurlschemehandler" : text
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(content.utf8)
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else { return nil }
        let clampedSize = max(120, min(pixelSize, 640))
        let scaleX = CGFloat(clampedSize) / outputImage.extent.width
        let scaleY = CGFloat(clampedSize) / outputImage.extent.height
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))

        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }

        let outData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            outData as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return outData as Data
    }

    /// 合成一段约 2 秒的 C 大调琶音 WAV（16-bit PCM, 22050Hz, Mono），用于验证 `<audio>` + `206 Partial Content`。
    public static func makeDemoChordWAV() -> Data {
        let sampleRate = 22050
        let durationSec = 2.0
        let sampleCount = Int(Double(sampleRate) * durationSec)
        let bytesPerSample = 2
        let dataByteCount = sampleCount * bytesPerSample

        var pcm = Data(capacity: 44 + dataByteCount)

        // RIFF / WAVE header
        pcm.append(contentsOf: "RIFF".utf8)
        pcm.append(littleEndianUInt32(UInt32(36 + dataByteCount)))
        pcm.append(contentsOf: "WAVE".utf8)
        pcm.append(contentsOf: "fmt ".utf8)
        pcm.append(littleEndianUInt32(16))
        pcm.append(littleEndianUInt16(1)) // PCM
        pcm.append(littleEndianUInt16(1)) // Mono
        pcm.append(littleEndianUInt32(UInt32(sampleRate)))
        pcm.append(littleEndianUInt32(UInt32(sampleRate * bytesPerSample)))
        pcm.append(littleEndianUInt16(UInt16(bytesPerSample)))
        pcm.append(littleEndianUInt16(16))
        pcm.append(contentsOf: "data".utf8)
        pcm.append(littleEndianUInt32(UInt32(dataByteCount)))

        // C5 - E5 - G5 - C6 柔和琶音
        let notes: [Double] = [523.25, 659.25, 783.99, 1046.50]
        let segmentSamples = sampleCount / notes.count

        for i in 0..<sampleCount {
            let noteIdx = min(i / segmentSamples, notes.count - 1)
            let localIdx = i - noteIdx * segmentSamples
            let localT = Double(localIdx) / Double(segmentSamples)
            let t = Double(i) / Double(sampleRate)

            // 柔和包络防爆音
            let attack = min(1.0, localT * 12.0)
            let decay = max(0.0, 1.0 - localT * 0.85)
            let env = attack * decay * 0.35

            let sample = sin(2.0 * .pi * notes[noteIdx] * t) * env
            let int16Sample = Int16(max(-1.0, min(1.0, sample)) * Double(Int16.max))
            pcm.append(littleEndianInt16(int16Sample))
        }

        return pcm
    }

    /// 基于字节长度与首尾采样的轻量强 ETag（用于演示 `If-None-Match` -> `304 Not Modified`）。
    public static func computeETag(for data: Data, variant: String = "orig") -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        let strideStep = max(1, data.count / 512)
        var idx = 0
        while idx < data.count {
            hash ^= UInt64(data[idx])
            hash = hash &* 1_099_511_628_211
            idx += strideStep
        }
        return "\"\(variant)-\(data.count)-\(String(hash, radix: 16))\""
    }

    private static func littleEndianUInt32(_ value: UInt32) -> Data {
        var v = value.littleEndian
        return Data(bytes: &v, count: MemoryLayout<UInt32>.size)
    }

    private static func littleEndianUInt16(_ value: UInt16) -> Data {
        var v = value.littleEndian
        return Data(bytes: &v, count: MemoryLayout<UInt16>.size)
    }

    private static func littleEndianInt16(_ value: Int16) -> Data {
        var v = value.littleEndian
        return Data(bytes: &v, count: MemoryLayout<Int16>.size)
    }
}
