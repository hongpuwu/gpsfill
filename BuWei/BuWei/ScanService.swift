import Foundation
import Photos

/// 一次扫描的统计结果
struct ScanSummary: Sendable {
    var totalPhotos = 0
    var missingPhotos = 0
    var totalVideos = 0
    var missingVideos = 0
    var missingRecent30Days = 0
    var scannedAt = Date()

    var missingTotal: Int { missingPhotos + missingVideos }

    static let empty = ScanSummary()
}

/// 扫描相册，统计「缺位置」的媒体。
/// M1 第 1 步只做统计，第 3 步会接上索引和匹配。
@MainActor
final class ScanService: ObservableObject {

    @Published private(set) var summary: ScanSummary?
    @Published private(set) var isScanning = false
    @Published private(set) var lastError: String?

    /// 截图、录屏默认不算「需要补位置」的媒体
    var skipScreenshots = true

    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        lastError = nil
        defer { isScanning = false }

        let skipShots = skipScreenshots
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()

        let result = await Task.detached(priority: .userInitiated) { () -> ScanSummary in
            var summary = ScanSummary()

            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

            PHAsset.fetchAssets(with: .image, options: options).enumerateObjects { asset, _, _ in
                summary.totalPhotos += 1
                if skipShots && asset.mediaSubtypes.contains(.photoScreenshot) { return }
                guard asset.location == nil else { return }
                summary.missingPhotos += 1
                if let date = asset.creationDate, date > cutoff {
                    summary.missingRecent30Days += 1
                }
            }

            PHAsset.fetchAssets(with: .video, options: options).enumerateObjects { asset, _, _ in
                summary.totalVideos += 1
                guard asset.location == nil else { return }
                summary.missingVideos += 1
                if let date = asset.creationDate, date > cutoff {
                    summary.missingRecent30Days += 1
                }
            }

            return summary
        }.value

        summary.scannedAt = Date()
        self.summary = result
    }
}
