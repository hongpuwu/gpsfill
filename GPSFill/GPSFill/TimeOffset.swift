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

/// 把本机轨迹和相册参考照片分成两份匹配器。
///
/// 相册可能同时包含同一 iCloud 账号下其他设备的照片，因此两者不能混在同一个
/// 锚点数组里建停留段。先看本机轨迹；轨迹没有结果时，才回退到相册参考。
/// 时间偏移只作用于「待补位置」的目标照片，参考照片和轨迹都保持原时间。
enum MediaMatcher {

    /// 一次扫描复用的匹配器。分别保存两类来源，匹配时按来源优先级取结果。
    struct Resolver: Sendable {
        private let track: Matcher
        private let photos: Matcher

        init(trackAnchors: [AnchorPoint],
             photoAnchors: [AnchorPoint],
             visitSpans: [VisitSpan]) {
            track = Matcher(anchors: trackAnchors, visitSpans: visitSpans)
            photos = Matcher(anchors: photoAnchors)
        }

        func match(_ date: Date) -> MatchResult {
            let trackResult = track.match(date)
            if trackResult.confidence != .none { return trackResult }
            return photos.match(date)
        }
    }

    static func matcher(trackAnchors: [AnchorPoint],
                        photoAnchors: [AnchorPoint],
                        visitSpans: [VisitSpan] = []) -> Resolver {
        Resolver(trackAnchors: trackAnchors,
                 photoAnchors: photoAnchors,
                 visitSpans: visitSpans)
    }

    static func match(item: MediaItem, with matcher: Resolver, offsetMinutes: Int) -> MatchResult {
        match(date: item.creationDate ?? .distantPast, with: matcher, offsetMinutes: offsetMinutes)
    }

    static func match(date: Date, with matcher: Resolver, offsetMinutes: Int) -> MatchResult {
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
