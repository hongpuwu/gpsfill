import Foundation
import CoreLocation
import SwiftData
import UIKit

/// 轨迹采集：Wake & Fix
///
/// 系统会在两个时机主动叫醒 App（显著位置变化 ≈500m、停留点进出），
/// 我们把每次唤醒当成免费定时器：收下系统给的坐标，精度不够才补一枪
/// 高精度定位，最多 6 秒，达标立刻停。
@MainActor
final class TrackRecorder: NSObject, ObservableObject {

    static let shared = TrackRecorder()

    // 唤醒后补定位的时长/精度门槛
    private static let fixTimeout: TimeInterval = 6

    // 去重阈值：还在原地时，多久 / 多远算「换了个地方」
    private static let sameSpotWindow: TimeInterval = 5 * 60
    private static let sameSpotRadius: Double = 40

    private static let goodAccuracy: CLLocationAccuracy = 60
    private static let wakeAccuracy: CLLocationAccuracy = 80

    @Published private(set) var isFixing = false
    @Published private(set) var anchorCount = 0
    @Published private(set) var todayCount = 0
    @Published private(set) var lastAnchorDate: Date?
    @Published private(set) var isMonitoring = false

    @Published var mode: TrackMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey)
            applyMode()
        }
    }

    private static let modeKey = "trackMode"

    private let manager = CLLocationManager()
    private var container: ModelContainer?

    private var fixStartedAt: Date?
    private var bestFix: CLLocation?
    private var timeoutTask: Task<Void, Never>?
    private var pendingReason: AnchorSource?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var lastFixAttempt: Date = .distantPast

    private var lastStored: AnchorPoint?

    private override init() {
        let raw = UserDefaults.standard.string(forKey: Self.modeKey)
        self.mode = TrackMode(rawValue: raw ?? "") ?? .standard
        super.init()

        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = kCLDistanceFilterNone
        manager.pausesLocationUpdatesAutomatically = true
        manager.activityType = .other
    }

    // MARK: - 生命周期

    /// 在 App 启动时调用（包括被系统在后台拉起）
    func prepare(container: ModelContainer) {
        self.container = container
        startMonitoring()
        pruneOldAnchors()
        refreshStats()
    }

    func startMonitoring() {
        guard CLLocationManager.locationServicesEnabled() else { return }
        let status = manager.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else { return }

        manager.startMonitoringSignificantLocationChanges()
        manager.startMonitoringVisits()
        applyMode()
        isMonitoring = true
    }

    func stopMonitoring() {
        manager.stopMonitoringSignificantLocationChanges()
        manager.stopMonitoringVisits()
        manager.stopUpdatingLocation()
        isMonitoring = false
    }

    private func applyMode() {
        switch mode {
        case .precise:
            // 高精度是连续定位；默认的「静止后自动暂停」会让它停几小时。
            manager.pausesLocationUpdatesAutomatically = false
            manager.allowsBackgroundLocationUpdates = true
            manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
            manager.startUpdatingLocation()

        case .standard:
            manager.pausesLocationUpdatesAutomatically = true
            manager.allowsBackgroundLocationUpdates = true
            manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            manager.stopUpdatingLocation()

        case .saver:
            manager.pausesLocationUpdatesAutomatically = true
            manager.allowsBackgroundLocationUpdates = false
            manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            manager.stopUpdatingLocation()
        }
    }

    /// 打开 App 时补一枪，间隔至少 3 分钟
    func fixOnLaunch() {
        guard mode != .precise else { return }
        // lastAnchorDate 是刚 refreshStats 从库里读出来的，比内存里的 lastStored 可靠
        if let last = lastAnchorDate, Date().timeIntervalSince(last) < 180 { return }
        beginFix(reason: .launch)
    }

    // MARK: - Wake & Fix

    private func beginFix(reason: AnchorSource) {
        guard mode != .saver else { return }
        if isFixing {
            pendingReason = reason
            return
        }
        // 60 秒内不重复补定位，避免系统连续唤醒时反复开 GPS
        guard Date().timeIntervalSince(lastFixAttempt) > 60 else { return }
        lastFixAttempt = Date()

        isFixing = true
        fixStartedAt = Date()
        bestFix = nil
        beginBackgroundTask()

        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        manager.startUpdatingLocation()

        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.fixTimeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.finishFix()
        }
    }

    private func finishFix() {
        timeoutTask?.cancel()
        timeoutTask = nil

        if isFixing {
            // 高精度模式本身就是连续更新：补定位结束后只把精度调回 10m，
            // 不能停更新，否则要等下次切模式或重启才恢复。
            if mode == .precise {
                manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
            } else {
                manager.stopUpdatingLocation()
                manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            }
        }

        if let fix = bestFix {
            store(location: fix, source: .wakeFix)
        }
        isFixing = false
        fixStartedAt = nil
        bestFix = nil
        endBackgroundTask()

        if let reason = pendingReason {
            pendingReason = nil
            // 稍等再补一次，让前一次 GPS 停下来
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                self?.beginFix(reason: reason)
            }
        }
    }

    // MARK: - 写入

    private func store(location: CLLocation, source: AnchorSource) {
        guard location.horizontalAccuracy > 0, location.horizontalAccuracy < 500 else { return }

        let point = AnchorPoint(timestamp: location.timestamp,
                                latitude: location.coordinate.latitude,
                                longitude: location.coordinate.longitude,
                                horizontalAccuracy: location.horizontalAccuracy,
                                source: source)

        guard let container else { return }
        let context = ModelContext(container)

        // 跟「库里最新的一条」比，而不是跟内存里的 lastStored 比。
        // 进程被反复拉起时 lastStored 是空的，那样会每次都白写一个点。
        var newest = FetchDescriptor<Anchor>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        newest.fetchLimit = 1
        if let previous = (try? context.fetch(newest))?.first?.point,
           !shouldKeep(point, than: previous) {
            return
        }

        context.insert(Anchor(timestamp: point.timestamp,
                              latitude: point.latitude,
                              longitude: point.longitude,
                              horizontalAccuracy: point.horizontalAccuracy,
                              source: point.source))
        do {
            try context.save()
            lastStored = point
            anchorCount += 1
            lastAnchorDate = point.timestamp
            if Calendar.current.isDateInToday(point.timestamp) {
                todayCount += 1
            }
        } catch {
            print("anchor save failed: \(error)")
        }
    }

    /// 这条要不要写进库
    ///
    /// 换个地方就记；还在原地时，只有精度「明显」变好才值得再记一条——
    /// 否则坐着不动一下午会攒出几百个同坐标的点，纯属噪音。
    private func shouldKeep(_ new: AnchorPoint, than old: AnchorPoint) -> Bool {
        let gap = abs(new.timestamp.timeIntervalSince(old.timestamp))
        let moved = distance(new, old)

        // 时间隔得够久、或者人动了 → 记
        if gap >= Self.sameSpotWindow || moved >= Self.sameSpotRadius { return true }

        // 还在原地：精度要变好 2 米以上、且幅度超过 10% 才算有进步
        let improvedBy = old.horizontalAccuracy - new.horizontalAccuracy
        let ratio = old.horizontalAccuracy > 0
            ? new.horizontalAccuracy / old.horizontalAccuracy
            : 1
        return improvedBy >= 2 && ratio <= 0.9
    }

    private func distance(_ a: AnchorPoint, _ b: AnchorPoint) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    // MARK: - 统计

    func refreshStats() {
        guard let container else { return }
        let context = ModelContext(container)
        let descriptor = FetchDescriptor<Anchor>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        guard let anchors = try? context.fetch(descriptor) else { return }

        anchorCount = anchors.count
        lastAnchorDate = anchors.first?.timestamp
        let startOfToday = Calendar.current.startOfDay(for: Date())
        todayCount = anchors.prefix { $0.timestamp >= startOfToday }.count
    }

    /// A3：90 天前的锚点降采样成每 30 分钟最多一个
    func pruneOldAnchors() {
        guard let container else { return }
        let context = ModelContext(container)
        let cutoff = Calendar.current.date(byAdding: .day, value: -90, to: Date()) ?? Date()

        let descriptor = FetchDescriptor<Anchor>(
            predicate: #Predicate { $0.timestamp < cutoff },
            sortBy: [SortDescriptor(\.timestamp, order: .forward)]
        )
        guard let old = try? context.fetch(descriptor), !old.isEmpty else { return }

        var lastKept: Date?
        var removed = 0
        for anchor in old {
            if let kept = lastKept, anchor.timestamp.timeIntervalSince(kept) < 1800 {
                context.delete(anchor)
                removed += 1
            } else {
                lastKept = anchor.timestamp
            }
        }
        if removed > 0 {
            try? context.save()
            print("pruned \(removed) old anchors")
        }
    }

    // MARK: - 后台执行

    private func beginBackgroundTask() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "wakeFix") { [weak self] in
            self?.finishFix()
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}

// MARK: - CLLocationManagerDelegate

extension TrackRecorder: CLLocationManagerDelegate {

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            if status == .authorizedAlways || status == .authorizedWhenInUse {
                self.startMonitoring()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let received = locations
        Task { @MainActor in
            self.handle(locations: received)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        let arrival = visit.arrivalDate
        let departure = visit.departureDate
        let coordinate = visit.coordinate
        let accuracy = visit.horizontalAccuracy
        Task { @MainActor in
            self.handleVisit(arrival: arrival, departure: departure, coordinate: coordinate, accuracy: accuracy)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            if self.isFixing { self.finishFix() }
        }
    }

    private func handle(locations: [CLLocation]) {
        let usable = locations.filter { $0.horizontalAccuracy > 0 && $0.horizontalAccuracy < 500 }
        guard let newest = usable.last else { return }

        if isFixing {
            // 挑精度最好的一次
            if let current = bestFix {
                if newest.horizontalAccuracy < current.horizontalAccuracy {
                    bestFix = newest
                }
            } else {
                bestFix = newest
            }
            if let best = bestFix, best.horizontalAccuracy <= Self.goodAccuracy {
                finishFix()
            }
            return
        }

        // 不是补定位期间的更新：可能是显著位置变化或停留点
        store(location: newest, source: .significantChange)

        if newest.horizontalAccuracy > Self.wakeAccuracy {
            beginFix(reason: .wakeFix)
        }
    }

    private func handleVisit(arrival: Date, departure: Date, coordinate: CLLocationCoordinate2D, accuracy: CLLocationAccuracy) {
        // CLVisit 的到/离时间是 distantPast / distantFuture 时表示还没发生
        let date = arrival != Date.distantPast ? arrival : Date()
        let location = CLLocation(coordinate: coordinate,
                                  altitude: 0,
                                  horizontalAccuracy: max(accuracy, 50),
                                  verticalAccuracy: -1,
                                  timestamp: date)
        store(location: location, source: .visit)

        if departure != Date.distantFuture, departure > arrival {
            let leftLocation = CLLocation(coordinate: coordinate,
                                          altitude: 0,
                                          horizontalAccuracy: max(accuracy, 50),
                                          verticalAccuracy: -1,
                                          timestamp: departure)
            store(location: leftLocation, source: .visit)

            if arrival != Date.distantPast {
                storeVisitSpan(arrival: arrival,
                               departure: departure,
                               coordinate: coordinate,
                               accuracy: accuracy)
            }
        }
    }

    /// 保存完整的 CLVisit 区间。即使两条 `.visit` 锚点之后被去重或删除，
    /// 这条记录仍然可以直接作为「这段时间在这里停留」的证据。
    private func storeVisitSpan(arrival: Date,
                                departure: Date,
                                coordinate: CLLocationCoordinate2D,
                                accuracy: CLLocationAccuracy) {
        guard departure.timeIntervalSince(arrival) >= 5 * 60,
              CLLocationCoordinate2DIsValid(coordinate),
              let container else { return }

        let context = ModelContext(container)
        let existing = (try? context.fetch(FetchDescriptor<VisitRecord>(
            predicate: #Predicate { $0.arrival == arrival && $0.departure == departure }
        ))) ?? []
        guard existing.isEmpty else { return }

        context.insert(VisitRecord(arrival: arrival,
                                   departure: departure,
                                   latitude: coordinate.latitude,
                                   longitude: coordinate.longitude,
                                   horizontalAccuracy: max(accuracy, 50)))
        try? context.save()
    }
}
