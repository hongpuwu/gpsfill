import Foundation
import SwiftUI
import Photos
import CoreLocation
import AVFoundation
import ImageIO

// MARK: - 日志模型

enum LogKind {
    case info, ok, fail, warn
}

struct LogLine: Identifiable {
    let id = UUID()
    let timeText: String
    let text: String
    let kind: LogKind
}

// MARK: - 验证引擎

@MainActor
final class ProbeEngine: ObservableObject {

    @Published private(set) var logs: [LogLine] = []
    @Published private(set) var isBusy = false
    @Published private(set) var photos: [PHAsset] = []
    @Published private(set) var videos: [PHAsset] = []
    @Published var selectedPhotoID: String?
    @Published var selectedVideoID: String?
    @Published private(set) var exportedURL: URL?

    private let locator = LocationProvider()
    private let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    // MARK: 日志

    func log(_ text: String, kind: LogKind = .info) {
        logs.append(LogLine(timeText: clock.string(from: Date()), text: text, kind: kind))
        print("[M0] \(text)")
    }

    func clearLog() { logs.removeAll() }

    func copyLog() -> String {
        logs.map { "\($0.timeText) \($0.text)" }.joined(separator: "\n")
    }

    // MARK: 1. 权限

    func requestPhotoAccess() async {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        log("照片库当前授权：\(Self.describe(current))")
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        switch status {
        case .authorized:
            log("照片库已授权（读写），可以改位置了", kind: .ok)
        case .limited:
            log("只拿到「有限访问」，只能看到你勾选的照片。请到 设置 > 隐私 > 照片 改成「完全访问」", kind: .warn)
        default:
            log("照片库未授权：\(Self.describe(status))", kind: .fail)
        }
    }

    func requestLocationAccess() async {
        let status = await locator.requestAuthorization()
        let ok = (status == .authorizedAlways || status == .authorizedWhenInUse)
        log("定位授权：\(Self.describe(status))", kind: ok ? .ok : .fail)
    }

    // MARK: 2. 扫描

    func scan() async {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) != .notDetermined else {
            log("请先点第 1 步申请照片权限", kind: .warn)
            return
        }

        isBusy = true
        defer { isBusy = false }

        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        opts.fetchLimit = 3000

        var photoTotal = 0
        var noLocationPhotos: [PHAsset] = []
        PHAsset.fetchAssets(with: .image, options: opts).enumerateObjects { asset, _, _ in
            photoTotal += 1
            if asset.location == nil { noLocationPhotos.append(asset) }
        }

        var videoTotal = 0
        var noLocationVideos: [PHAsset] = []
        PHAsset.fetchAssets(with: .video, options: opts).enumerateObjects { asset, _, _ in
            videoTotal += 1
            if asset.location == nil { noLocationVideos.append(asset) }
        }

        photos = noLocationPhotos
        videos = noLocationVideos
        if selectedPhotoID == nil { selectedPhotoID = noLocationPhotos.first?.localIdentifier }
        if selectedVideoID == nil { selectedVideoID = noLocationVideos.first?.localIdentifier }

        log("扫描最近 \(photoTotal + videoTotal) 个媒体：照片 \(photoTotal) 个（缺位置 \(noLocationPhotos.count)），视频 \(videoTotal) 个（缺位置 \(noLocationVideos.count)）", kind: .ok)

        if noLocationPhotos.isEmpty && noLocationVideos.isEmpty {
            log("没有找到缺位置的媒体。先导一张没有 GPS 的照片或视频进相册再扫。", kind: .warn)
        }
    }

    // MARK: 3. 写入位置（数据库层）

    var selectedPhoto: PHAsset? {
        photos.first { $0.localIdentifier == selectedPhotoID }
    }

    var selectedVideo: PHAsset? {
        videos.first { $0.localIdentifier == selectedVideoID }
    }

    func tagSelectedPhoto() async { await tag(selectedPhoto, label: "照片") }
    func tagSelectedVideo() async { await tag(selectedVideo, label: "视频") }

    private func tag(_ asset: PHAsset?, label: String, fixing fixed: CLLocation? = nil) async {
        guard let asset else {
            log("还没选中要写入的\(label)", kind: .warn)
            return
        }

        isBusy = true
        defer { isBusy = false }

        log("【\(label)】写入前，数据库位置：\(Self.coordText(asset.location))")

        do {
            let loc: CLLocation
            if let fixed {
                loc = fixed
            } else {
                loc = try await locator.currentLocation()
            }
            log("当前位置：\(Self.coordText(loc))")

            try await Self.changeLibrary {
                let request = PHAssetChangeRequest(for: asset)
                request.location = loc
            }

            // 重新取一次，确认变更落库
            let fresh = PHAsset.fetchAssets(withLocalIdentifiers: [asset.localIdentifier], options: nil).firstObject
            let after = fresh?.location
            log("【\(label)】写入后，数据库位置：\(Self.coordText(after))",
                kind: after == nil ? .fail : .ok)

            if after == nil {
                log("写入没生效。可能是「有限访问」，或资产不可编辑（例如共享相簿里的媒体）", kind: .warn)
            }
        } catch {
            log("【\(label)】写入失败：\(error.localizedDescription)", kind: .fail)
        }
    }

    // MARK: 4. 导出原文件并检查文件内的 GPS

    func inspectSelectedPhoto() async { await inspect(selectedPhoto, isVideo: false) }
    func inspectSelectedVideo() async { await inspect(selectedVideo, isVideo: true) }

    private func inspect(_ asset: PHAsset?, isVideo: Bool) async {
        guard let asset else {
            log("还没选中要检查的媒体", kind: .warn)
            return
        }

        isBusy = true
        defer { isBusy = false }

        do {
            let url = try await Self.exportOriginal(asset)
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let size = (attrs?[.size] as? Int) ?? 0
            let sizeText = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
            log("已导出原文件：\(url.lastPathComponent)（\(sizeText)）")

            let dbLoc = PHAsset.fetchAssets(withLocalIdentifiers: [asset.localIdentifier], options: nil)
                .firstObject?.location
            log("数据库层位置：\(Self.coordText(dbLoc))")

            if isVideo {
                await inspectVideoFile(url)
            } else {
                inspectImageFile(url)
            }

            exportedURL = url
        } catch {
            log("导出/检查失败：\(error.localizedDescription)", kind: .fail)
        }
    }

    private func inspectImageFile(_ url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            log("读不出图片元数据（格式可能不支持）", kind: .fail)
            return
        }

        guard let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any] else {
            log("❌ 文件里没有 GPS 段 —— 说明只写进数据库，没写进文件", kind: .fail)
            return
        }

        let lat = gps[kCGImagePropertyGPSLatitude] as? Double
        let latRef = gps[kCGImagePropertyGPSLatitudeRef] as? String
        let lon = gps[kCGImagePropertyGPSLongitude] as? Double
        let lonRef = gps[kCGImagePropertyGPSLongitudeRef] as? String
        log("✅ 文件里有 GPS：\(latRef ?? "")\(lat ?? .nan) \(lonRef ?? "")\(lon ?? .nan)", kind: .ok)
    }

    private func inspectVideoFile(_ url: URL) async {
        let avAsset = AVURLAsset(url: url)

        var items: [AVMetadataItem] = []
        do {
            items.append(contentsOf: try await avAsset.load(.commonMetadata))
            for format in try await avAsset.load(.availableMetadataFormats) {
                items.append(contentsOf: try await avAsset.loadMetadata(for: format))
            }
        } catch {
            log("读取视频元数据失败：\(error.localizedDescription)", kind: .fail)
            return
        }

        log("视频元数据共 \(items.count) 条，开始找位置字段…")

        var found: [String] = []
        for item in items {
            let identifier = item.identifier?.rawValue ?? ""
            let lowered = identifier.lowercased()
            guard lowered.contains("location") || lowered.contains("iso6709") || lowered.contains("gps") else {
                continue
            }
            let value = (try? await item.load(.stringValue)) ?? nil
            found.append("\(identifier) = \(value ?? "(非文本值)")")
        }

        if found.isEmpty {
            log("❌ 视频文件里没有位置元数据 —— 说明只写进数据库，没写进文件", kind: .fail)
        } else {
            for line in found {
                log("✅ \(line)", kind: .ok)
            }
        }
    }

    // MARK: 自动验证（模拟器 / 调试用）

    func autoProbe() async {
        log("=== 自动验证模式启动 ===")
        await requestPhotoAccess()
        await scan()

        // 用固定坐标，避免模拟器没有定位
        let fixed = CLLocation(latitude: 31.2304, longitude: 121.4737)

        if let photo = photos.first {
            await tag(photo, label: "照片", fixing: fixed)
        } else {
            log("没有缺位置的照片可测", kind: .warn)
        }

        if let video = videos.first {
            await tag(video, label: "视频", fixing: fixed)
        } else {
            log("没有缺位置的视频可测", kind: .warn)
        }

        await inspect(photos.first, isVideo: false)
        await inspect(videos.first, isVideo: true)

        log("=== 自动验证结束 ===")
    }

    // MARK: 检查最近导入的媒体是否自带位置

    func reportLatest() async {
        log("=== 最近 8 个媒体的位置情况 ===")
        await requestPhotoAccess()

        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        opts.fetchLimit = 8

        var rows: [(String, String, Bool)] = []
        PHAsset.fetchAssets(with: opts).enumerateObjects { asset, _, _ in
            let kind = asset.mediaType == .video ? "视频" : "照片"
            let name = PHAssetResource.assetResources(for: asset).first?.originalFilename ?? "(无文件名)"
            let location = asset.location.map {
                String(format: "%.4f, %.4f", $0.coordinate.latitude, $0.coordinate.longitude)
            } ?? "无"
            rows.append((kind, "\(name) → \(location)", asset.location != nil))
        }

        for row in rows {
            log("\(row.0) \(row.1)", kind: row.2 ? .ok : .warn)
        }
    }

    // MARK: 导出路径探针
    // 目的：分辨「数据库层写入」到底会不会跟着各种导出路径进到文件里。
    // A = PHAssetResourceManager（原始资源，M0 一开始用的）
    // C = requestExportSession（相册分享走的就是这条路）

    func runExportProbe() async {
        log("=== 导出路径探针 ===")
        await requestPhotoAccess()

        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        opts.fetchLimit = 50

        var candidates: [PHAsset] = []
        PHAsset.fetchAssets(with: .video, options: opts).enumerateObjects { asset, _, _ in
            if asset.location != nil { candidates.append(asset) }
        }
        guard !candidates.isEmpty else {
            log("相册里没有「带数据库位置」的视频，先用第 3 步写一个再来", kind: .warn)
            return
        }

        // 关键：必须挑「数据库有位置、但文件本身没 GPS」的样本，否则测不出东西
        var target: PHAsset?
        var originalURL: URL?
        for asset in candidates {
            guard let url = try? await Self.exportOriginal(asset) else { continue }
            if await Self.videoLocationString(url) == nil {
                target = asset
                originalURL = url
                break
            }
        }

        guard let video = target, let original = originalURL else {
            log("没找到符合条件的样本（文件无 GPS + 数据库有位置）", kind: .warn)
            return
        }

        let name = PHAssetResource.assetResources(for: video).first?.originalFilename ?? "?"
        log("目标视频：\(name)")
        log("数据库位置：\(Self.coordText(video.location))")

        let gpsA = await Self.videoLocationString(original) ?? "无"
        log("A. PHAssetResourceManager（原始资源）→ \(gpsA)", kind: gpsA == "无" ? .warn : .ok)

        do {
            let url = try await Self.exportViaSession(video)
            let gpsC = await Self.videoLocationString(url) ?? "无"
            log("C. requestExportSession(.current) → \(gpsC)", kind: gpsC == "无" ? .warn : .ok)
        } catch {
            log("C. requestExportSession 失败：\(error.localizedDescription)", kind: .fail)
        }

        log("=== 探针结束 ===")
    }

    /// 模拟相册分享的导出路径
    private static func exportViaSession(_ asset: PHAsset) async throws -> URL {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.version = .current
        options.deliveryMode = .highQualityFormat

        let session: AVAssetExportSession = try await withCheckedThrowingContinuation { cont in
            PHImageManager.default().requestExportSession(
                forVideo: asset,
                options: options,
                exportPreset: AVAssetExportPresetPassthrough
            ) { session, _ in
                if let session {
                    cont.resume(returning: session)
                } else {
                    cont.resume(throwing: NSError(domain: "M0", code: 50, userInfo: [
                        NSLocalizedDescriptionKey: "拿不到导出会话"
                    ]))
                }
            }
        }

        let output = try newOutputURL(named: "session_\(UUID().uuidString).mov")
        try? FileManager.default.removeItem(at: output)
        session.outputURL = output
        session.outputFileType = .mov

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously {
                cont.resume()
            }
        }

        guard session.status == .completed else {
            let reason = session.error?.localizedDescription ?? "状态 \(session.status.rawValue)"
            throw NSError(domain: "M0", code: 51, userInfo: [
                NSLocalizedDescriptionKey: "导出失败：\(reason)"
            ])
        }
        return output
    }

    // MARK: 文件层实验（把 GPS 写进文件本身）

    func runFileLayerProbe() async {
        log("=== 文件层写入实验 ===")
        await requestPhotoAccess()

        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        opts.fetchLimit = 1

        let coordinate = CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737)

        if let photo = PHAsset.fetchAssets(with: .image, options: opts).firstObject {
            do {
                let source = try await Self.exportOriginal(photo)
                let output = try Self.newOutputURL(named: "geo_" + source.lastPathComponent)
                let ok = try Self.writeGPSToImage(source: source, output: output, coordinate: coordinate)
                if ok, let gps = Self.imageGPS(output) {
                    log("✅ 图片文件已带 GPS：\(gps) → \(output.lastPathComponent)", kind: .ok)
                } else {
                    log("❌ 图片写入后仍读不到 GPS", kind: .fail)
                }
            } catch {
                log("图片文件层失败：\(error.localizedDescription)", kind: .fail)
            }
        } else {
            log("相册里没有照片", kind: .warn)
        }

        if let video = PHAsset.fetchAssets(with: .video, options: opts).firstObject {
            do {
                let source = try await Self.exportOriginal(video)
                let name = "geo_" + source.deletingPathExtension().lastPathComponent + ".mov"
                let output = try Self.newOutputURL(named: name)
                try await Self.writeGPSToVideo(source: source, output: output, coordinate: coordinate)
                if let gps = await Self.videoLocationString(output) {
                    log("✅ 视频文件已带 GPS：\(gps) → \(output.lastPathComponent)", kind: .ok)
                } else {
                    log("❌ 视频写入后仍读不到 GPS", kind: .fail)
                }
            } catch {
                log("视频文件层失败：\(error.localizedDescription)", kind: .fail)
            }
        } else {
            log("相册里没有视频", kind: .warn)
        }

        log("输出目录：\(Self.outputDirectory.path)")
    }

    private static var outputDirectory: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Geotagged", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func newOutputURL(named name: String) throws -> URL {
        let url = outputDirectory.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: url)
        return url
    }

    /// 无损改写图片元数据（不重新编码），把 GPS 写进 EXIF。
    /// 实测：JPEG/PNG 用「合并」模式即可；HEIC 在合并模式下会静默丢掉 GPS，必须整体替换。
    @discardableResult
    private static func writeGPSToImage(
        source: URL,
        output: URL,
        coordinate: CLLocationCoordinate2D
    ) throws -> Bool {
        do {
            try attemptImageWrite(source: source, output: output, coordinate: coordinate, merge: true)
            if imageGPS(output) != nil { return true }
        } catch {
            // 合并模式失败，走下面的整体替换
        }

        try? FileManager.default.removeItem(at: output)
        _ = try? attemptImageWrite(source: source, output: output, coordinate: coordinate, merge: false)
        return imageGPS(output) != nil
    }

    private static func attemptImageWrite(
        source: URL,
        output: URL,
        coordinate: CLLocationCoordinate2D,
        merge: Bool
    ) throws {
        guard let src = CGImageSourceCreateWithURL(source as CFURL, nil),
              let type = CGImageSourceGetType(src) else {
            throw NSError(domain: "M0", code: 30, userInfo: [NSLocalizedDescriptionKey: "读不出图片源"])
        }
        guard let dest = CGImageDestinationCreateWithURL(output as CFURL, type, 1, nil) else {
            throw NSError(domain: "M0", code: 31, userInfo: [NSLocalizedDescriptionKey: "创建输出失败"])
        }

        let metadata: CGMutableImageMetadata
        if let existing = CGImageSourceCopyMetadataAtIndex(src, 0, nil),
           let copy = CGImageMetadataCreateMutableCopy(existing) {
            metadata = copy
        } else {
            metadata = CGImageMetadataCreateMutable()
        }

        let latValue = abs(coordinate.latitude) as NSNumber
        let lonValue = abs(coordinate.longitude) as NSNumber
        _ = CGImageMetadataSetValueMatchingImageProperty(
            metadata, kCGImagePropertyGPSDictionary, kCGImagePropertyGPSLatitude, latValue)
        _ = CGImageMetadataSetValueMatchingImageProperty(
            metadata, kCGImagePropertyGPSDictionary, kCGImagePropertyGPSLatitudeRef,
            (coordinate.latitude >= 0 ? "N" : "S") as CFString)
        _ = CGImageMetadataSetValueMatchingImageProperty(
            metadata, kCGImagePropertyGPSDictionary, kCGImagePropertyGPSLongitude, lonValue)
        _ = CGImageMetadataSetValueMatchingImageProperty(
            metadata, kCGImagePropertyGPSDictionary, kCGImagePropertyGPSLongitudeRef,
            (coordinate.longitude >= 0 ? "E" : "W") as CFString)

        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: metadata,
            kCGImageDestinationMergeMetadata: merge,
        ]

        var error: Unmanaged<CFError>?
        let ok = CGImageDestinationCopyImageSource(dest, src, options as CFDictionary, &error)
        if !ok {
            let message = error.map { String(describing: $0.takeRetainedValue()) } ?? "未知错误"
            throw NSError(domain: "M0", code: 32, userInfo: [
                NSLocalizedDescriptionKey: "写入图片元数据失败：\(message)"
            ])
        }
    }

    /// 重封装视频（不重新编码），加上 QuickTime 的 ISO6709 位置
    private static func writeGPSToVideo(
        source: URL,
        output: URL,
        coordinate: CLLocationCoordinate2D
    ) async throws {
        let asset = AVURLAsset(url: source)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw NSError(domain: "M0", code: 40, userInfo: [NSLocalizedDescriptionKey: "无法创建导出会话"])
        }

        session.outputURL = output
        session.outputFileType = .mov
        session.shouldOptimizeForNetworkUse = false

        var metadata: [AVMetadataItem] = (try? await asset.load(.commonMetadata)) ?? []
        if let formats = try? await asset.load(.availableMetadataFormats) {
            for format in formats {
                if let items = try? await asset.loadMetadata(for: format) {
                    metadata.append(contentsOf: items)
                }
            }
        }
        // 去掉旧的位置项，避免重复
        metadata.removeAll { ($0.identifier?.rawValue ?? "").lowercased().contains("location") }

        let locationItem = AVMutableMetadataItem()
        locationItem.keySpace = .quickTimeMetadata
        locationItem.key = "com.apple.quicktime.location.ISO6709" as NSString
        locationItem.value = String(
            format: "%+08.5f%+09.5f/", coordinate.latitude, coordinate.longitude
        ) as NSString
        locationItem.dataType = "com.apple.metadata.datatype.UTF-8"
        metadata.append(locationItem)
        session.metadata = metadata

        try? FileManager.default.removeItem(at: output)

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously {
                cont.resume()
            }
        }

        guard session.status == .completed else {
            let reason = session.error?.localizedDescription ?? "状态 \(session.status.rawValue)"
            throw NSError(domain: "M0", code: 41, userInfo: [
                NSLocalizedDescriptionKey: "视频导出失败：\(reason)"
            ])
        }
    }

    private static func imageGPS(_ url: URL) -> String? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
              let lat = gps[kCGImagePropertyGPSLatitude] as? Double,
              let lon = gps[kCGImagePropertyGPSLongitude] as? Double else {
            return nil
        }
        return String(format: "%.5f, %.5f", lat, lon)
    }

    private static func videoLocationString(_ url: URL) async -> String? {
        let asset = AVURLAsset(url: url)
        var all: [AVMetadataItem] = (try? await asset.load(.commonMetadata)) ?? []
        if let formats = try? await asset.load(.availableMetadataFormats) {
            for format in formats {
                if let items = try? await asset.loadMetadata(for: format) {
                    all.append(contentsOf: items)
                }
            }
        }
        for item in all {
            let identifier = (item.identifier?.rawValue ?? "").lowercased()
            if identifier.contains("location") || identifier.contains("iso6709") {
                if let value = (try? await item.load(.stringValue)) ?? nil {
                    return value
                }
            }
        }
        return nil
    }

    // MARK: 工具

    private static func exportOriginal(_ asset: PHAsset) async throws -> URL {
        let resources = PHAssetResource.assetResources(for: asset)
        let usable: [PHAssetResourceType] = [.photo, .video, .fullSizePhoto, .fullSizeVideo]
        guard let resource = resources.first(where: { usable.contains($0.type) }) ?? resources.first else {
            throw NSError(domain: "M0", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "这个资产没有可用资源（共享相簿里的媒体通常如此）"
            ])
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("M0Export", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(resource.originalFilename)
        try? FileManager.default.removeItem(at: url)

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: nil) { error in
                if let error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume()
                }
            }
        }
        return url
    }

    private static func changeLibrary(_ block: @escaping () -> Void) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges(block) { success, error in
                if success {
                    cont.resume()
                } else {
                    cont.resume(throwing: error ?? NSError(domain: "M0", code: 2, userInfo: [
                        NSLocalizedDescriptionKey: "照片库变更未成功"
                    ]))
                }
            }
        }
    }

    private static func coordText(_ location: CLLocation?) -> String {
        guard let location else { return "无" }
        return String(
            format: "%.6f, %.6f（±%.0fm）",
            location.coordinate.latitude,
            location.coordinate.longitude,
            location.horizontalAccuracy
        )
    }

    private static func describe(_ status: PHAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "未决定"
        case .restricted: return "受限"
        case .denied: return "已拒绝"
        case .authorized: return "已授权"
        case .limited: return "有限访问"
        @unknown default: return "未知(\(status.rawValue))"
        }
    }

    private static func describe(_ status: CLAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "未决定"
        case .restricted: return "受限"
        case .denied: return "已拒绝"
        case .authorizedAlways: return "始终允许"
        case .authorizedWhenInUse: return "使用期间允许"
        @unknown default: return "未知(\(status.rawValue))"
        }
    }
}
