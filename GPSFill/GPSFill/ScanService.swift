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
    /// 相册里本来就带位置的照片/视频，按时间正序。只给匹配当参考，不写库
    var referenceAnchors: [AnchorPoint] = []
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

                // 一律不碰已经有位置的；但把它们当参考锚点（位置 + 拍摄时间）
                if let location = asset.location {
                    outcome.alreadyLocated += 1
                    if let date = asset.creationDate,
                       CLLocationCoordinate2DIsValid(location.coordinate) {
                        let rawAccuracy = location.horizontalAccuracy
                        let accuracy = rawAccuracy > 0 ? min(rawAccuracy, 300) : 65
                        outcome.referenceAnchors.append(
                            AnchorPoint(timestamp: date,
                                        latitude: location.coordinate.latitude,
                                        longitude: location.coordinate.longitude,
                                        horizontalAccuracy: accuracy,
                                        source: .photoReference))
                    }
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

        outcome.referenceAnchors.sort { $0.timestamp < $1.timestamp }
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
    /// 照片时间偏移（分钟）
    @Published private(set) var timeOffsetMinutes: Int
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
    private var matcher: MediaMatcher.Resolver?
    private var trackAnchors: [AnchorPoint] = []
    private var visitSpans: [VisitSpan] = []
    private var photoAnchors: [AnchorPoint] = []
    private var lastScanAt: Date?
    /// 相册有增删/外部改动就置位，下次前台补扫一次
    private var needsRescan = true
    /// 自己刚写完的那几秒，别把自己的改动当成「相册变了」
    private var ignoreChangesUntil: Date = .distantPast

    override init() {
        #if DEBUG
        // 调试用：启动时直接设一个照片时间偏移，方便反复验证地图预览
        if let raw = ProcessInfo.processInfo.environment["GPSFILL_DEBUG_TIME_OFFSET"],
           let value = Int(raw) {
            TimeOffset.currentMinutes = value
        }
        #endif
        let raw = UserDefaults.standard.string(forKey: Self.rangeKey)
        self.range = ScanRange(rawValue: raw ?? "") ?? .today
        self.timeOffsetMinutes = TimeOffset.currentMinutes
        super.init()
        PHPhotoLibrary.shared().register(self)
    }

    var skipScreenshots: Bool {
        get { UserDefaults.standard.object(forKey: "skipScreenshots") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "skipScreenshots") }
    }

    var isScanned: Bool { outcome != nil }

    var latestMissingDay: Date? {
        guard let date = outcome?.missing.first?.creationDate else { return nil }
        return Calendar.current.startOfDay(for: date)
    }

    /// 「指定地点」打开时地图先对准最近一次记录的位置。
    /// 轨迹没有时，用相册里最近一张带位置的照片。
    var latestAnchorCoordinate: CLLocationCoordinate2D? {
        switch (trackAnchors.last, photoAnchors.last) {
        case let (track?, photo?):
            return photo.timestamp > track.timestamp ? photo.coordinate : track.coordinate
        case let (track?, nil):
            return track.coordinate
        case let (nil, photo?):
            return photo.coordinate
        case (nil, nil):
            return nil
        }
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
        let visits = ((try? context.fetch(FetchDescriptor<VisitRecord>())) ?? []).map(\.span)
        let photos = outcome.referenceAnchors
        let offset = timeOffsetMinutes
        let items = outcome.missing

        let (matcher, rows) = await Task.detached(priority: .userInitiated) {
            let matcher = MediaMatcher.matcher(trackAnchors: points,
                                               photoAnchors: photos,
                                               visitSpans: visits)
            let rows = items.map {
                MediaRow(item: $0,
                         match: MediaMatcher.match(item: $0,
                                                   with: matcher,
                                                   offsetMinutes: offset))
            }
            return (matcher, rows)
        }.value

        self.outcome = outcome
        self.trackAnchors = points
        self.visitSpans = visits
        self.photoAnchors = photos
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
        let offset = timeOffsetMinutes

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
            items.map {
                MediaRow(item: $0,
                         match: MediaMatcher.match(item: $0,
                                                   with: matcher,
                                                   offsetMinutes: offset))
            }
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

    // MARK: - 时间偏移

    /// 应用新的照片时间偏移，并把现有匹配全部重算。
    /// 如果扫描/重算正在跑，先等它结束，避免两份结果互相覆盖。
    func setTimeOffset(_ minutes: Int) async {
        let value = TimeOffset.clamped(minutes)
        guard value != timeOffsetMinutes else { return }
        timeOffsetMinutes = value
        TimeOffset.currentMinutes = value
        guard outcome != nil else { return }

        while isWorking {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }

        isWorking = true
        defer { isWorking = false }
        guard let outcome else { return }

        let track = trackAnchors
        let visits = visitSpans
        let photos = photoAnchors
        let items = outcome.missing
        let offset = value
        let (matcher, rows) = await Task.detached(priority: .userInitiated) {
            let matcher = MediaMatcher.matcher(trackAnchors: track,
                                               photoAnchors: photos,
                                               visitSpans: visits)
            let rows = items.map {
                MediaRow(item: $0,
                         match: MediaMatcher.match(item: $0,
                                                   with: matcher,
                                                   offsetMinutes: offset))
            }
            return (matcher, rows)
        }.value

        self.matcher = matcher
        self.allRows = rows
        applyRange()
    }

    /// 时间校准页：按某个偏移，预览某一天（按原始拍摄日期分组）会匹配到哪里
    func preview(day: Date, offsetMinutes: Int) async -> MatchPreview {
        guard let outcome else { return MatchPreview() }

        let calendar = Calendar.current
        let items = outcome.missing.filter {
            guard let date = $0.creationDate else { return false }
            return calendar.isDate(date, inSameDayAs: day)
        }
        guard !items.isEmpty else { return MatchPreview() }

        let offset = TimeOffset.clamped(offsetMinutes)
        let track = trackAnchors
        let visits = visitSpans
        let photos = photoAnchors
        let rows = await Task.detached(priority: .userInitiated) {
            let matcher = MediaMatcher.matcher(trackAnchors: track,
                                               photoAnchors: photos,
                                               visitSpans: visits)
            return items.map {
                MediaRow(item: $0,
                         match: MediaMatcher.match(item: $0,
                                                   with: matcher,
                                                   offsetMinutes: offset))
            }
        }.value

        var preview = MatchPreview()
        preview.totalCount = items.count
        preview.rows = rows
        for row in rows {
            guard let latitude = row.match.latitude,
                  let longitude = row.match.longitude else { continue }
            preview.pins.append(MatchPreview.Pin(id: row.id,
                                                 latitude: latitude,
                                                 longitude: longitude,
                                                 confidence: row.match.confidence))
        }
        return preview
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
