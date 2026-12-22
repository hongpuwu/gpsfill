import Foundation
import CoreLocation

/// 一次匹配的结果
struct MatchResult: Sendable, Hashable {
    var confidence: Confidence
    var latitude: Double?
    var longitude: Double?
    /// 大概的误差半径（米），用来显示「±30m」
    var radius: Double?
    /// 依据，详情页展示用
    var note: String

    static let none = MatchResult(confidence: .none, note: String(localized: "附近没有可用的位置"))

    var hasPosition: Bool { latitude != nil && longitude != nil }

    var radiusText: String? {
        guard let radius else { return nil }
        if radius < 100 { return "±\(Int(radius.rounded()))m" }
        if radius < 1000 { return "±\(Int((radius / 10).rounded()) * 10)m" }
        return String(format: "±%.1fkm", radius / 1000)
    }
}

/// 把拍摄时间对到轨迹上
struct Matcher: Sendable {

    private let anchors: [AnchorPoint]
    private let stays: [Stay]
    /// 一次已结束 CLVisit 直接给出的停留区间。它比锚点聚类更可信：
    /// 区间内偶尔插入一条位置不同的显著位置变化点，不应把它切断。
    private let visitStays: [Stay]

    // 规则阈值（见方案 §5.2）
    private static let stayMinDuration: TimeInterval = 5 * 60
    private static let stayMaxGap: TimeInterval = 20 * 60
    /// 原地不动时，显著位置变化 / 停留事件本身就可能断上很久。只要空档两端的
    /// 锚点还几乎在同一位置，空档内就可以按同一段停留来匹配。
    /// 上限覆盖在一处待一整天的情况。
    private static let stayBridgeMaxGap: TimeInterval = 24 * 60 * 60
    private static let stayBridgeRadius: Double = 50
    private static let stayRadius: Double = 150

    private static let interpolateMaxGap: TimeInterval = 5 * 60
    private static let interpolateMaxAccuracy: Double = 100

    private static let closeGap: TimeInterval = 2 * 60
    private static let farGap: TimeInterval = 10 * 60

    init(anchors: [AnchorPoint], visitSpans: [VisitSpan] = []) {
        let sorted = anchors.filter(\.isValid).sorted { $0.timestamp < $1.timestamp }
        self.anchors = sorted
        self.stays = Self.buildStays(sorted)
        self.visitStays = Self.buildVisitStays(visitSpans, anchors: sorted)
    }

    var anchorCount: Int { anchors.count }
    var stayCount: Int { stays.count + visitStays.count }
    var isEmpty: Bool { anchors.isEmpty && visitStays.isEmpty }

    // MARK: - 匹配

    func match(_ date: Date) -> MatchResult {
        guard !isEmpty else { return .none }

        // 1a. 落在一次已确认的 CLVisit 区间里。区间是系统直接给的「到达 → 离开」，
        // 不受区间中间某条位置不同的 SLC 锚点影响。
        if let stay = visitStays.first(where: { $0.contains(date) }) {
            let radius = max(stay.radius, 20)
            return MatchResult(confidence: .high,
                               latitude: stay.latitude,
                               longitude: stay.longitude,
                               radius: radius,
                               note: String(localized: "当时在这里停留了 \(Self.durationText(stay.duration))"))
        }

        // 1b. 落在锚点聚类出来的普通停留段里
        if let stay = stay(containing: date, in: stays) {
            let radius = max(stay.radius, 20)
            return MatchResult(confidence: .high,
                               latitude: stay.latitude,
                               longitude: stay.longitude,
                               radius: radius,
                               note: String(localized: "当时在这里停留了 \(Self.durationText(stay.duration))"))
        }

        let before = indexBefore(date)
        let after = indexAfter(date)

        // 2. 前后都有锚点
        if let i = before, let j = after, j == i + 1 {
            let prev = anchors[i]
            let next = anchors[j]
            let gap = next.timestamp.timeIntervalSince(prev.timestamp)
            if gap < Self.interpolateMaxGap,
               prev.horizontalAccuracy < Self.interpolateMaxAccuracy,
               next.horizontalAccuracy < Self.interpolateMaxAccuracy {
                let ratio = gap > 0 ? date.timeIntervalSince(prev.timestamp) / gap : 0
                let lat = prev.latitude + (next.latitude - prev.latitude) * ratio
                let lon = prev.longitude + (next.longitude - prev.longitude) * ratio
                let radius = max(prev.horizontalAccuracy, next.horizontalAccuracy)
                return MatchResult(confidence: .high,
                                   latitude: lat,
                                   longitude: lon,
                                   radius: radius,
                                   note: String(localized: "在两点之间，前后间隔 \(Self.durationText(gap))"))
            }
        }

        // 3. 单侧锚点：找时间上最近的那个
        guard let nearest = nearestAnchor(to: date) else { return .none }
        let delta = abs(nearest.timestamp.timeIntervalSince(date))

        if delta < Self.closeGap {
            return MatchResult(confidence: .medium,
                               latitude: nearest.latitude,
                               longitude: nearest.longitude,
                               radius: nearest.horizontalAccuracy,
                               note: String(localized: "差 \(Int(delta.rounded())) 秒有记录"))
        }

        if delta <= Self.farGap {
            return MatchResult(confidence: .medium,
                               latitude: nearest.latitude,
                               longitude: nearest.longitude,
                               radius: nearest.horizontalAccuracy * 0.5,
                               note: String(localized: "差 \(Int((delta / 60).rounded())) 分钟有记录"))
        }

        return MatchResult(confidence: .none,
                           note: String(localized: "附近最近的记录也差了 \(Int((delta / 60).rounded())) 分钟"))
    }

    // MARK: - 索引

    private func indexBefore(_ date: Date) -> Int? {
        var low = 0
        var high = anchors.count - 1
        var result: Int?
        while low <= high {
            let mid = (low + high) / 2
            if anchors[mid].timestamp <= date {
                result = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return result
    }

    private func indexAfter(_ date: Date) -> Int? {
        var low = 0
        var high = anchors.count - 1
        var result: Int?
        while low <= high {
            let mid = (low + high) / 2
            if anchors[mid].timestamp >= date {
                result = mid
                high = mid - 1
            } else {
                low = mid + 1
            }
        }
        return result
    }

    private func nearestAnchor(to date: Date) -> AnchorPoint? {
        let before = indexBefore(date)
        let after = indexAfter(date)
        switch (before, after) {
        case let (b?, a?):
            let db = abs(anchors[b].timestamp.timeIntervalSince(date))
            let da = abs(anchors[a].timestamp.timeIntervalSince(date))
            return db <= da ? anchors[b] : anchors[a]
        case let (b?, nil):
            return anchors[b]
        case let (nil, a?):
            return anchors[a]
        default:
            return nil
        }
    }

    /// 停留段按开始时间递增且互不重叠，直接用二分找，别在照片锚点多时线性扫。
    private func stay(containing date: Date, in stays: [Stay]) -> Stay? {
        var low = 0
        var high = stays.count - 1
        var candidate: Int?
        while low <= high {
            let mid = (low + high) / 2
            if stays[mid].start <= date {
                candidate = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        guard let candidate, stays[candidate].contains(date) else { return nil }
        return stays[candidate]
    }

    // MARK: - 停留段

    private struct VisitKey: Hashable {
        let latitude: Double
        let longitude: Double
        let horizontalAccuracy: Double
    }

    private static func buildStays(_ anchors: [AnchorPoint]) -> [Stay] {
        guard anchors.count >= 2 else { return [] }
        var stays: [Stay] = []
        var index = 0

        while index < anchors.count {
            let start = anchors[index]
            var end = index
            while end + 1 < anchors.count {
                let next = anchors[end + 1]
                let gap = next.timestamp.timeIntervalSince(anchors[end].timestamp)
                let spread = distance(from: start, to: next)
                guard spread < stayRadius else { break }

                if gap >= stayMaxGap {
                    // 常规的短间隔照旧；对长时间空档，只有两端几乎原地不动才桥接。
                    guard gap <= stayBridgeMaxGap,
                          distance(from: anchors[end], to: next) < stayBridgeRadius else { break }
                }
                end += 1
            }

            let duration = anchors[end].timestamp.timeIntervalSince(start.timestamp)
            if duration >= stayMinDuration {
                let slice = anchors[index...end]
                let count = Double(slice.count)
                let lat = slice.reduce(0) { $0 + $1.latitude } / count
                let lon = slice.reduce(0) { $0 + $1.longitude } / count
                let radius = slice.reduce(0) { max($0, distance(lat: lat, lon: lon, to: $1)) }
                stays.append(Stay(start: start.timestamp,
                                  end: anchors[end].timestamp,
                                  latitude: lat,
                                  longitude: lon,
                                  radius: min(max(radius, 20), 300)))
            }

            index = max(end, index + 1)
        }
        return stays
    }

    /// 把 CLVisit 的完整区间变成停留段。
    ///
    /// 1.0.4 及以前的库没有 `VisitRecord`，只有同一个 CLVisit 的 arrival/departure
    /// 两条 `.visit` 锚点（坐标和精度相同）。这里兼容这组旧数据：只按坐标 + 精度
    /// **完全一致** 的 visit 锚点组取首尾，不与旁边的锚点做模糊配对。
    private static func buildVisitStays(_ visitSpans: [VisitSpan],
                                        anchors: [AnchorPoint]) -> [Stay] {
        var spans = visitSpans

        let legacyGroups = Dictionary(grouping: anchors.filter { $0.source == .visit }) {
            VisitKey(latitude: $0.latitude,
                     longitude: $0.longitude,
                     horizontalAccuracy: $0.horizontalAccuracy)
        }
        for group in legacyGroups.values where group.count >= 2 {
            guard let first = group.min(by: { $0.timestamp < $1.timestamp }),
                  let last = group.max(by: { $0.timestamp < $1.timestamp }) else { continue }
            let gap = last.timestamp.timeIntervalSince(first.timestamp)
            guard gap >= stayMinDuration, gap <= stayBridgeMaxGap else { continue }
            spans.append(VisitSpan(start: first.timestamp,
                                   end: last.timestamp,
                                   latitude: first.latitude,
                                   longitude: first.longitude,
                                   horizontalAccuracy: first.horizontalAccuracy))
        }

        var stays: [Stay] = []
        for span in spans {
            guard span.end.timeIntervalSince(span.start) >= stayMinDuration,
                  CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: span.latitude,
                                                                         longitude: span.longitude))
            else { continue }

            let inside = anchors.filter {
                $0.timestamp >= span.start && $0.timestamp <= span.end
            }
            // CLVisit 给的是访问中心（今天这条 90.5m）。区间内若有更准的点
            // （今天的 09:20:32，19.3m），用它的坐标做中心；没有才用 visit 坐标。
            let best = inside.min { $0.horizontalAccuracy < $1.horizontalAccuracy }
            stays.append(Stay(start: span.start,
                              end: span.end,
                              latitude: best?.latitude ?? span.latitude,
                              longitude: best?.longitude ?? span.longitude,
                              radius: min(max(best?.horizontalAccuracy ?? span.horizontalAccuracy, 20), 300)))
        }
        return stays.sorted { $0.start < $1.start }
    }

    private static func distance(from a: AnchorPoint, to b: AnchorPoint) -> Double {
        distance(lat: a.latitude, lon: a.longitude, to: b)
    }

    private static func distance(lat: Double, lon: Double, to point: AnchorPoint) -> Double {
        CLLocation(latitude: lat, longitude: lon)
            .distance(from: CLLocation(latitude: point.latitude, longitude: point.longitude))
    }

    static func durationText(_ interval: TimeInterval) -> String {
        let minutes = Int(interval / 60)
        if minutes < 60 { return String(localized: "\(minutes) 分钟") }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0
            ? String(localized: "\(hours) 小时")
            : String(localized: "\(hours) 小时 \(rest) 分钟")
    }
}
