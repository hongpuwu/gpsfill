import Foundation
import SwiftData

// MARK: - 锚点：位置采集的最小单位

@Model
final class Anchor {
    /// 采集时刻
    var timestamp: Date
    var latitude: Double
    var longitude: Double
    /// 水平精度（米），越小越可信
    var horizontalAccuracy: Double
    /// 来源：significantChange / visit / precise / manual
    var sourceRaw: String

    init(timestamp: Date,
         latitude: Double,
         longitude: Double,
         horizontalAccuracy: Double,
         sourceRaw: String) {
        self.timestamp = timestamp
        self.latitude = latitude
        self.longitude = longitude
        self.horizontalAccuracy = horizontalAccuracy
        self.sourceRaw = sourceRaw
    }
}

extension Anchor {
    var sourceLabel: String {
        switch sourceRaw {
        case "visit": return "停留"
        case "precise": return "高精度"
        case "manual": return "手动"
        default: return "轨迹"
        }
    }
}

// MARK: - 媒体索引：避免每次全库重扫

enum MediaStatus: String, Codable {
    case pending      // 缺位置，待处理
    case tagged       // 已补全
    case skipped      // 主动跳过
    case failed       // 处理失败
}

@Model
final class MediaRecord {
    @Attribute(.unique) var localIdentifier: String
    var creationDate: Date?
    var mediaTypeRaw: Int
    var statusRaw: String
    var appliedLatitude: Double?
    var appliedLongitude: Double?
    var confidenceRaw: String?
    var lastChecked: Date

    init(localIdentifier: String,
         creationDate: Date?,
         mediaTypeRaw: Int,
         statusRaw: String = MediaStatus.pending.rawValue,
         confidenceRaw: String? = nil) {
        self.localIdentifier = localIdentifier
        self.creationDate = creationDate
        self.mediaTypeRaw = mediaTypeRaw
        self.statusRaw = statusRaw
        self.confidenceRaw = confidenceRaw
        self.lastChecked = Date()
    }
}

// MARK: - 操作日志：支持撤销

@Model
final class TagOperation {
    var timestamp: Date
    var localIdentifier: String
    var latitude: Double
    var longitude: Double
    var sourceRaw: String
    var confidenceRaw: String
    /// 撤销时用来判断原值是否为空
    var previousHadLocation: Bool

    init(timestamp: Date = Date(),
         localIdentifier: String,
         latitude: Double,
         longitude: Double,
         sourceRaw: String,
         confidenceRaw: String,
         previousHadLocation: Bool) {
        self.timestamp = timestamp
        self.localIdentifier = localIdentifier
        self.latitude = latitude
        self.longitude = longitude
        self.sourceRaw = sourceRaw
        self.confidenceRaw = confidenceRaw
        self.previousHadLocation = previousHadLocation
    }
}
