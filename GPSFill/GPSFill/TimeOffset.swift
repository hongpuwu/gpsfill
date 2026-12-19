import Foundation
import CoreLocation

/// 照片时间偏移：相机钟不准 / 跨时区时，整体平移照片时间去对参考位置。
enum TimeOffset {

    static let key = "photoTimeOffsetMinutes"
    /// 最大 ±24 小时
    static let limitMinutes = 24 * 60

    static var currentMinutes: Int {
        get { clamped(UserDefaults.standard.integer(forKey: key)) }
        set { UserDefaults.standard.set(clamped(newValue), forKey: key) }
    }

    static func clamped(_ minutes: Int) -> Int {
        min(max(minutes, -limitMinutes), limitMinutes)
    }

    static func shifted(_ date: Date, by minutes: Int) -> Date {
        guard minutes != 0 else { return date }
        return date.addingTimeInterval(TimeInterval(minutes * 60))
    }

    /// 「+7 小时 30 分钟」这种带符号的显示文案
    static func text(_ minutes: Int) -> String {
        guard minutes != 0 else { return String(localized: "不偏移") }
        let sign = minutes > 0 ? "+" : "−"
        let total = abs(minutes)
        let hours = total / 60
        let mins = total % 60
        if hours == 0 { return sign + String(localized: "\(mins) 分钟") }
        if mins == 0 { return sign + String(localized: "\(hours) 小时") }
        return sign + String(localized: "\(hours) 小时 \(mins) 分钟")
    }
}

/// 把轨迹锚点和相册里带定位的照片合成一份匹配器。
/// 时间偏移只作用于「待补位置」的目标照片，参考照片和轨迹都保持原时间。
enum MediaMatcher {

    static func matcher(trackAnchors: [AnchorPoint],
                        photoAnchors: [AnchorPoint]) -> Matcher {
        Matcher(anchors: trackAnchors + photoAnchors)
    }

    static func match(item: MediaItem, with matcher: Matcher, offsetMinutes: Int) -> MatchResult {
        match(date: item.creationDate ?? .distantPast, with: matcher, offsetMinutes: offsetMinutes)
    }

    static func match(date: Date, with matcher: Matcher, offsetMinutes: Int) -> MatchResult {
        matcher.match(TimeOffset.shifted(date, by: offsetMinutes))
    }
}

/// 时间校准页「某一天」的地图预览
struct MatchPreview: Sendable {

    struct Pin: Identifiable, Hashable, Sendable {
        let id: String
        let latitude: Double
        let longitude: Double
        let confidence: Confidence

        var coordinate: CLLocationCoordinate2D {
            CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
    }

    var pins: [Pin] = []
    /// 这一天所有缺位置的文件（按原始拍摄时间倒序），给照片预览条用
    var rows: [MediaRow] = []
    var totalCount = 0

    var highCount: Int { pins.filter { $0.confidence == .high }.count }
    var mediumCount: Int { pins.filter { $0.confidence == .medium }.count }
    var matchedCount: Int { pins.count }
}
