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
        return String(localized: "照片")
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

struct MediaRow: Identifiable, Hashable, Sendable {
    let item: MediaItem
    let match: MatchResult

    var id: String { item.localIdentifier }
    var date: Date { item.creationDate ?? .distantPast }
    var day: Date { Calendar.current.startOfDay(for: date) }
}

// MARK: - 把扫描和匹配串起来

@MainActor
final class MediaLibrary: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {

    @Published private(set) var outcome: ScanOutcome?
    /// 全库「缺位置」的文件，按拍摄时间倒序。列表都从这里派生
    @Published private(set) var allRows: [MediaRow] = []
    /// 当前范围内能补的（高 + 中）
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
    /// 数据版本号：列表页拿它当缓存 key，免得每次打勾都重新分组
    @Published private(set) var revision = 0

    @Published var range: ScanRange {
        didSet {
            UserDefaults.standard.set(range.rawValue, forKey: Self.rangeKey)
            applyRange()
        }
    }

    private static let rangeKey = "scanRange"

    private let recorder = TrackRecorder.shared
    private var matcher: Matcher?
    private var lastScanAt: Date?
    /// 相册有增删/外部改动就置位，下次前台补扫一次
    private var needsRescan = true
    /// 自己刚写完的那几秒，别把自己的改动当成「相册变了」
    private var ignoreChangesUntil: Date = .distantPast

    override init() {
        let raw = UserDefaults.standard.string(forKey: Self.rangeKey)
        self.range = ScanRange(rawValue: raw ?? "") ?? .today
        super.init()
        PHPhotoLibrary.shared().register(self)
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

    /// force = true 用于下拉刷新、切「跳过截图」这类确实需要重扫的场合；
    /// 普通回前台走节流，一分钟内且有缓存就不重复扫 4 万多张
    func refresh(force: Bool = false) async {
        guard !isWorking else { return }
        if !force, !needsRescan, let lastScanAt, Date().timeIntervalSince(lastScanAt) < 60 {
            return
        }

        isWorking = true
        defer { isWorking = false }

        let skipScreenshots = self.skipScreenshots
        let outcome = await LibraryScanner.scan(skipScreenshots: skipScreenshots)

        // 锚点数量不多，主线程取；匹配是重活，丢到后台算
        let context = ModelContext(Persistence.shared.container)
        let anchors = (try? context.fetch(FetchDescriptor<Anchor>(
            sortBy: [SortDescriptor(\.timestamp, order: .forward)]))) ?? []
        let points = anchors.map(\.point)
        let matcher = Matcher(anchors: points)
        let items = outcome.items(in: .all)

        let rows = await Task.detached(priority: .userInitiated) {
            items.map { MediaRow(item: $0, match: matcher.match($0.creationDate ?? .distantPast)) }
        }.value

        self.outcome = outcome
        self.matcher = matcher
        self.allRows = rows
        self.anchorSummary = AnchorSummary(points: points)
        self.lastScanAt = Date()
        self.needsRescan = false
        applyRange()

        recorder.refreshStats()
    }

    /// 刚补完的一批：直接从内存里摘掉，不再全量重扫
    func handleWritten(ids: [String]) {
        guard !ids.isEmpty else { return }
        let set = Set(ids)
        allRows.removeAll { set.contains($0.id) }

        if var outcome {
            let before = outcome.missing.count
            outcome.missing.removeAll { set.contains($0.localIdentifier) }
            outcome.alreadyLocated += max(0, before - outcome.missing.count)
            self.outcome = outcome
        }

        ignoreChangesUntil = Date().addingTimeInterval(10)
        applyRange()
    }

    /// 撤销之后把这些文件按「缺位置」放回列表，同样不重扫全库
    func handleUndone(ids: [String]) async {
        guard !ids.isEmpty, let matcher else { return }

        let skip = skipScreenshots
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var items: [MediaItem] = []
        assets.enumerateObjects { asset, _, _ in
            guard asset.location == nil, let date = asset.creationDate else { return }
            if skip {
                if asset.mediaSubtypes.contains(.photoScreenshot) { return }
                if asset.mediaSubtypes.contains(.videoScreenRecording) { return }
            }
            items.append(MediaItem(localIdentifier: asset.localIdentifier,
                                   creationDate: date,
                                   isVideo: asset.mediaType == .video,
                                   duration: asset.duration))
        }
        guard !items.isEmpty else { return }

        let rows = await Task.detached(priority: .userInitiated) {
            items.map { MediaRow(item: $0, match: matcher.match($0.creationDate ?? .distantPast)) }
        }.value

        let existing = Set(allRows.map(\.id))
        let fresh = rows.filter { !existing.contains($0.id) }
        guard !fresh.isEmpty else { return }

        allRows.append(contentsOf: fresh)
        allRows.sort { $0.date > $1.date }

        if var outcome {
            outcome.missing.append(contentsOf: items)
            outcome.missing.sort { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
            outcome.alreadyLocated = max(0, outcome.alreadyLocated - fresh.count)
            self.outcome = outcome
        }

        ignoreChangesUntil = Date().addingTimeInterval(10)
        applyRange()
    }

    private func applyRange() {
        let start = range.startDate()
        let inRange = start.map { s in allRows.filter { $0.date >= s } } ?? allRows

        locatable = inRange.filter { $0.match.confidence != .none }
        unmatched = inRange.filter { $0.match.confidence == .none }
        allUnmatched = allRows.filter { $0.match.confidence == .none }
        unmatchedAllCount = allUnmatched.count
        matchInfo = MatchInfo(rows: inRange)
        revision &+= 1
    }

    // MARK: - 相册变化

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            // 刚写完的那几秒是自己的改动，不用重扫
            if Date() < self.ignoreChangesUntil { return }
            self.needsRescan = true
        }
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
