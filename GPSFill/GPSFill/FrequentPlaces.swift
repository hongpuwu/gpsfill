import Foundation
import CoreLocation

// MARK: - 常去地点

/// 从轨迹里聚类出来的「老去的地方」。
/// 不用用户手动收藏，也不需要联网——纯粹从自己的轨迹点推。
struct FrequentPlace: Identifiable, Sendable {
    let latitude: Double
    let longitude: Double
    /// 在这片区域一共待了多久（分钟）
    let dwellMinutes: Int
    /// 有记录的天数
    let days: Int
    let lastSeen: Date
    let sampleCount: Int

    var id: String { String(format: "%.4f,%.4f", latitude, longitude) }
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

enum FrequentPlaces {

    /// 300 米内算同一个地方；累计停留 20 分钟以上才算「常去」
    private static let radius: Double = 300
    private static let minDwell: TimeInterval = 20 * 60
    /// 两次记录间隔超过 30 分钟就不算连续停留
    private static let maxGap: TimeInterval = 30 * 60
    /// 只看最近这些天：更早对「常去」没参考价值，也能把点数压住
    private static let window: Int = 30
    /// 网格边长（度）。300 米约 0.0027°，取 0.003 让相邻格完整覆盖
    private static let cell: Double = 0.003

    static func compute(from anchors: [AnchorPoint], limit: Int = 5, now: Date = Date()) -> [FrequentPlace] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -window, to: now) ?? .distantPast
        let points = anchors
            .filter { $0.isValid && $0.timestamp >= cutoff }
            .sorted { $0.timestamp < $1.timestamp }
        guard points.count >= 2 else { return [] }

        // 并查集 + 网格分桶：每个点只跟同格和相邻格的点比距离，
        // 不然几千个点两两比就是上千万次计算，打开页面会卡住
        var parent = Array(0..<points.count)
        func root(_ x: Int) -> Int {
            var x = x
            while parent[x] != x {
                parent[x] = parent[parent[x]]
                x = parent[x]
            }
            return x
        }
        func union(_ a: Int, _ b: Int) {
            let ra = root(a), rb = root(b)
            if ra != rb { parent[rb] = ra }
        }

        var buckets: [Cell: [Int]] = [:]
        for (index, point) in points.enumerated() {
            buckets[Cell(point), default: []].append(index)
        }

        for (index, point) in points.enumerated() {
            let home = Cell(point)
            for dx in -1...1 {
                for dy in -1...1 {
                    guard let candidates = buckets[Cell(x: home.x + dx, y: home.y + dy)] else { continue }
                    for other in candidates where other > index {
                        if distance(point, points[other]) <= radius {
                            union(index, other)
                        }
                    }
                }
            }
        }

        var clusters: [Int: [AnchorPoint]] = [:]
        for (index, point) in points.enumerated() {
            clusters[root(index), default: []].append(point)
        }

        var places: [FrequentPlace] = []
        for cluster in clusters.values {
            guard cluster.count >= 2 else { continue }

            let sorted = cluster.sorted { $0.timestamp < $1.timestamp }
            var dwell: TimeInterval = 0
            for i in 1..<sorted.count {
                let gap = sorted[i].timestamp.timeIntervalSince(sorted[i - 1].timestamp)
                dwell += min(gap, maxGap)
            }
            guard dwell >= minDwell else { continue }

            let count = Double(sorted.count)
            let lat = sorted.reduce(0) { $0 + $1.latitude } / count
            let lon = sorted.reduce(0) { $0 + $1.longitude } / count
            let days = Set(sorted.map { Calendar.current.startOfDay(for: $0.timestamp) }).count

            places.append(FrequentPlace(latitude: lat,
                                        longitude: lon,
                                        dwellMinutes: Int(dwell / 60),
                                        days: days,
                                        lastSeen: sorted.last?.timestamp ?? now,
                                        sampleCount: sorted.count))
        }

        return places
            .sorted { $0.dwellMinutes > $1.dwellMinutes }
            .prefix(limit)
            .map { $0 }
    }

    private struct Cell: Hashable {
        let x: Int
        let y: Int

        init(x: Int, y: Int) {
            self.x = x
            self.y = y
        }

        init(_ point: AnchorPoint) {
            x = Int((point.latitude / cell).rounded(.down))
            y = Int((point.longitude / cell).rounded(.down))
        }
    }

    /// 近似平面距离：比每次都造 CLLocation 快一个量级，300 米这个精度够用
    private static func distance(_ a: AnchorPoint, _ b: AnchorPoint) -> Double {
        let dLat = (a.latitude - b.latitude) * 111_320
        let dLon = (a.longitude - b.longitude) * 111_320 * cos(a.latitude * .pi / 180)
        return (dLat * dLat + dLon * dLon).squareRoot()
    }
}
