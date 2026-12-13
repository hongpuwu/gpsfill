import Foundation
import Photos
import SwiftData
import CoreLocation

// MARK: - 一条缺位置的媒体

struct MediaItem: Identifiable, Hashable, Sendable {
    let localIdentifier: String
    let creationDate: Date?
    let isVideo: Bool
    let duration: TimeInterval

    var id: String { localIdentifier }

    var kindLabel: String {
        if isVideo {
            let seconds = Int(duration.rounded())
            return String(format: "%d:%02d", seconds / 60, seconds % 60)
        }
        return "照片"
    }
}

// MARK: - 一次扫描的结果

struct ScanOutcome: Sendable {
    /// 缺位置、且有拍摄时间的媒体（按时间倒序）
    var missing: [MediaItem] = []
    /// 缺位置但没有拍摄时间，按方案直接跳过
    var noDate = 0
    /// 已经有位置的，不碰
    var alreadyLocated = 0
    var totalScanned = 0
    var scannedAt = Date()

    func items(in range: ScanRange, now: Date = Date()) -> [MediaItem] {
        guard let start = range.startDate(now: now) else { return missing }
        return missing.filter { ($0.creationDate ?? .distantPast) >= start }
    }
}

// MARK: - 扫描

enum LibraryScanner {

    static func scan(skipScreenshots: Bool) async -> ScanOutcome {
        await Task.detached(priority: .userInitiated) {
            run(skipScreenshots: skipScreenshots)
        }.value
    }

    private static func run(skipScreenshots: Bool) -> ScanOutcome {
        var outcome = ScanOutcome()

        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.includeHiddenAssets = false

        for type in [PHAssetMediaType.image, PHAssetMediaType.video] {
            let result = PHAsset.fetchAssets(with: type, options: options)
            result.enumerateObjects { asset, _, _ in
                outcome.totalScanned += 1

                // 一律不碰已经有位置的
                guard asset.location == nil else {
                    outcome.alreadyLocated += 1
                    return
                }

                if skipScreenshots {
                    if asset.mediaSubtypes.contains(.photoScreenshot) { return }
                    if asset.mediaSubtypes.contains(.videoScreenRecording) { return }
                }

                guard let date = asset.creationDate else {
                    outcome.noDate += 1
                    return
                }

                outcome.missing.append(MediaItem(localIdentifier: asset.localIdentifier,
                                                 creationDate: date,
                                                 isVideo: asset.mediaType == .video,
                                                 duration: asset.duration))
            }
        }

        return outcome
    }
}

// MARK: - 匹配结果行

struct MediaRow: Identifiable, Hashable {
    let item: MediaItem
    let match: MatchResult

    var id: String { item.localIdentifier }
    var date: Date { item.creationDate ?? .distantPast }
    var day: Date { Calendar.current.startOfDay(for: date) }
}

// MARK: - 把扫描和匹配串起来

@MainActor
final class MediaLibrary: ObservableObject {

    @Published private(set) var outcome: ScanOutcome?
    /// 能补的（高 + 中）
    @Published private(set) var locatable: [MediaRow] = []
    /// 当前范围内没有轨迹的
    @Published private(set) var unmatched: [MediaRow] = []
    /// 全库没有轨迹的（历史补漏用，不受扫描范围影响）
    @Published private(set) var allUnmatched: [MediaRow] = []
    /// 全库里没有轨迹的总数（首页用）
    @Published private(set) var unmatchedAllCount = 0
    @Published private(set) var isWorking = false
    @Published private(set) var matchInfo = MatchInfo()
    @Published private(set) var anchorSummary = AnchorSummary()

    @Published var range: ScanRange {
        didSet {
            UserDefaults.standard.set(range.rawValue, forKey: Self.rangeKey)
            applyRange()
        }
    }

    private static let rangeKey = "scanRange"

    private let recorder = TrackRecorder.shared
    private var lastScan: ScanOutcome?
    private var matcher: Matcher?

    init() {
        let raw = UserDefaults.standard.string(forKey: Self.rangeKey)
        self.range = ScanRange(rawValue: raw ?? "") ?? .today
    }

    var skipScreenshots: Bool {
        get { UserDefaults.standard.object(forKey: "skipScreenshots") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "skipScreenshots") }
    }

    var isScanned: Bool { outcome != nil }

    /// 「指定地点」打开时地图先对准最近一次记录的位置
    var latestAnchorCoordinate: CLLocationCoordinate2D? {
        guard let lat = anchorSummary.latestLatitude,
              let lon = anchorSummary.latestLongitude else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    // MARK: - 刷新

    func refresh() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }

        let outcome = await LibraryScanner.scan(skipScreenshots: skipScreenshots)
        lastScan = outcome
        self.outcome = outcome

        rebuildMatches()
        recorder.refreshStats()
    }

    /// 只用已有扫描结果重算匹配（锚点变了、范围变了都走这里）
    private func rebuildMatches() {
        guard let outcome = lastScan else { return }

        // 每次用全新的 context，保证读到采集器刚写进去的点
        let context = ModelContext(Persistence.shared.container)
        let descriptor = FetchDescriptor<Anchor>(sortBy: [SortDescriptor(\.timestamp, order: .forward)])
        let anchors = (try? context.fetch(descriptor)) ?? []
        let points = anchors.map(\.point)
        let matcher = Matcher(anchors: points)
        self.matcher = matcher

        let allRows = outcome.items(in: .all).map {
            MediaRow(item: $0, match: matcher.match($0.creationDate ?? .distantPast))
        }

        allUnmatched = allRows.filter { $0.match.confidence == .none }
        unmatchedAllCount = allUnmatched.count

        applyRange(rows: allRows)
        anchorSummary = AnchorSummary(points: points)
    }

    private func applyRange() {
        guard let outcome else { return }
        let allRows = outcome.items(in: .all).map {
            MediaRow(item: $0, match: (matcher ?? Matcher(anchors: [])).match($0.creationDate ?? .distantPast))
        }
        applyRange(rows: allRows)
    }

    private func applyRange(rows: [MediaRow]) {
        let start = range.startDate()
        let inRange = start == nil ? rows : rows.filter { $0.date >= start! }
        locatable = inRange.filter { $0.match.confidence != .none }
        unmatched = inRange.filter { $0.match.confidence == .none }
        matchInfo = MatchInfo(rows: inRange)
    }
}

// MARK: - 小统计块

struct MatchInfo: Sendable {
    var high = 0
    var medium = 0
    var none = 0

    init() {}

    init(rows: [MediaRow]) {
        for row in rows {
            switch row.match.confidence {
            case .high: high += 1
            case .medium: medium += 1
            case .none: none += 1
            }
        }
    }

    var total: Int { high + medium + none }
}

struct AnchorSummary: Sendable {
    var count = 0
    var todayCount = 0
    var latest: Date?
    var spanHours: Double = 0
    var latestLatitude: Double?
    var latestLongitude: Double?

    init() {}

    init(points: [AnchorPoint]) {
        count = points.count
        latest = points.last?.timestamp
        let startOfToday = Calendar.current.startOfDay(for: Date())
        todayCount = points.filter { $0.timestamp >= startOfToday }.count
        if let first = points.first?.timestamp, let last = points.last?.timestamp {
            spanHours = last.timeIntervalSince(first) / 3600
        }
        if let last = points.last {
            latestLatitude = last.latitude
            latestLongitude = last.longitude
        }
    }
}
