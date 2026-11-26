#!/usr/bin/env swift
//
// inspect_media.swift
// 在 Mac 上检查一个文件里到底有没有 GPS。
// 用法：swift tools/inspect_media.swift 文件1 文件2 ...
//

import Foundation
import ImageIO
import AVFoundation

let paths = Array(CommandLine.arguments.dropFirst())

guard !paths.isEmpty else {
    print("用法: swift tools/inspect_media.swift <文件>...")
    exit(1)
}

func inspectImage(_ url: URL) {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
        print("  ❌ 读不出图片")
        return
    }
    guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
        print("  ❌ 读不出属性")
        return
    }

    let width = props[kCGImagePropertyPixelWidth] ?? "?"
    let height = props[kCGImagePropertyPixelHeight] ?? "?"
    print("  图片 \(width) x \(height)")

    if let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any], !gps.isEmpty {
        let lat = gps[kCGImagePropertyGPSLatitude] ?? "?"
        let latRef = gps[kCGImagePropertyGPSLatitudeRef] ?? "?"
        let lon = gps[kCGImagePropertyGPSLongitude] ?? "?"
        let lonRef = gps[kCGImagePropertyGPSLongitudeRef] ?? "?"
        print("  ✅ EXIF GPS: \(latRef)\(lat) \(lonRef)\(lon)")
    } else {
        print("  ❌ 无 EXIF GPS")
    }

    let keys = props.keys.map { $0 as String }.sorted()
    print("  顶层元数据键: \(keys.joined(separator: ", "))")
}

func inspectVideo(_ url: URL) {
    let asset = AVURLAsset(url: url)
    let semaphore = DispatchSemaphore(value: 0)
    var lines: [String] = []

    Task {
        do {
            var items = try await asset.load(.commonMetadata)
            for format in try await asset.load(.availableMetadataFormats) {
                items += try await asset.loadMetadata(for: format)
            }
            lines.append("  元数据条数: \(items.count)")

            var found = false
            for item in items {
                let identifier = item.identifier?.rawValue ?? "?"
                let lowered = identifier.lowercased()
                guard lowered.contains("location") || lowered.contains("iso6709") else { continue }
                let value = (try? await item.load(.stringValue)) ?? nil
                lines.append("  ✅ \(identifier) = \(value ?? "(非文本值)")")
                found = true
            }
            if !found {
                lines.append("  ❌ 没有位置元数据")
            }

            if let duration = try? await asset.load(.duration) {
                lines.append("  时长: \(String(format: "%.1f", CMTimeGetSeconds(duration))) 秒")
            }
        } catch {
            lines.append("  ❌ 读取失败: \(error.localizedDescription)")
        }
        semaphore.signal()
    }

    semaphore.wait()
    lines.forEach { print($0) }
}

for path in paths {
    let url = URL(fileURLWithPath: path)
    print("📄 \(url.lastPathComponent)")

    guard FileManager.default.fileExists(atPath: url.path) else {
        print("  ❌ 文件不存在")
        continue
    }

    let ext = url.pathExtension.lowercased()
    if ["mov", "mp4", "m4v"].contains(ext) {
        inspectVideo(url)
    } else {
        inspectImage(url)
    }

    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    print("  大小: \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))")
    print("")
}
