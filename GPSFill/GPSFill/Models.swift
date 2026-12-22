import Foundation
import SwiftData
import CoreLocation

// MARK: - 采集来源

enum AnchorSource: String, Codable, Sendable {
    /// 系统因显著位置变化（约 500m）在后台叫醒 App 时给的坐标
    case significantChange
    /// 系统报告的停留点进出
    case visit
    /// 唤醒后补的一次高精度定位
    case wakeFix
    /// 打开 App 时补的一枪
    case launch
    /// 用户手动触发
    case manual
    /// 相册里本来就带位置的照片/视频，只参与匹配，不入库
    case photoReference

    var label: String {
        switch self {
        case .significantChange: return String(localized: "轨迹")
        case .visit: return String(localized: "停留")
        case .wakeFix: return String(localized: "精确定位")
        case .launch: return String(localized: "打开时补")
        case .manual: return String(localized: "手动")
        case .photoReference: return String(localized: "相册参考")
        }
    }
}

// MARK: - 锚点：位置采集的最小单位（持久化）

@Model
final class Anchor {
    /// 采集时刻
    var timestamp: Date
    var latitude: Double
    var longitude: Double
    /// 水平精度（米），越小越可信
    var horizontalAccuracy: Double
    var sourceRaw: String

    init(timestamp: Date,
         latitude: Double,
         longitude: Double,
         horizontalAccuracy: Double,
         source: AnchorSource) {
        self.timestamp = timestamp
        self.latitude = latitude
        self.longitude = longitude
        self.horizontalAccuracy = horizontalAccuracy
        self.sourceRaw = source.rawValue
    }
}

extension Anchor {
    var source: AnchorSource {
        AnchorSource(rawValue: sourceRaw) ?? .significantChange
    }

    /// 转成可跨线程传递的值类型，匹配时不再碰 SwiftData
    var point: AnchorPoint {
        AnchorPoint(timestamp: timestamp,
                    latitude: latitude,
                    longitude: longitude,
                    horizontalAccuracy: horizontalAccuracy,
                    source: source)
    }
}

// MARK: - 锚点的值类型副本

struct AnchorPoint: Sendable, Hashable, Identifiable {
    var timestamp: Date
    var latitude: Double
    var longitude: Double
    var horizontalAccuracy: Double
    var source: AnchorSource

    var id: String { "\(timestamp.timeIntervalSince1970)-\(latitude)-\(longitude)" }
    var isValid: Bool { horizontalAccuracy > 0 && horizontalAccuracy < 500 }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

// MARK: - 停留段（由锚点推导，不单独存库）

struct Stay: Sendable, Hashable {
    var start: Date
    var end: Date
    var latitude: Double
    var longitude: Double
    /// 停留期间锚点的最大散布半径（米）
    var radius: Double

    var duration: TimeInterval { end.timeIntervalSince(start) }

    func contains(_ date: Date) -> Bool {
        date >= start && date <= end
    }
}

// MARK: - 匹配置信度

enum Confidence: String, Codable, Sendable, Comparable {
    case none
    case medium
    case high

    var label: String {
        switch self {
        case .high: return String(localized: "很可能")
        case .medium: return String(localized: "可能")
        case .none: return String(localized: "没匹配")
        }
    }

    /// 默认是否勾选（A4：中置信也默认勾上，但依然要用户点「补全」才写）
    var defaultSelected: Bool { self != .none }

    private var order: Int {
        switch self {
        case .none: return 0
        case .medium: return 1
        case .high: return 2
        }
    }

    static func < (lhs: Confidence, rhs: Confidence) -> Bool {
        lhs.order < rhs.order
    }
}

// MARK: - 写入来源

enum TagSource: String, Codable, Sendable {
    /// 由轨迹匹配得出
    case track
    /// 用户手动指定地点（搜索或地图选点）
    case manualPlace

    var label: String {
        switch self {
        case .track: return String(localized: "轨迹")
        case .manualPlace: return String(localized: "指定地点")
        }
    }

    var icon: String {
        switch self {
        case .track: return "location.north.line"
        case .manualPlace: return "mappin.and.ellipse"
        }
    }
}

// MARK: - 操作日志：支持撤销

@Model
final class TagOperation {
    var timestamp: Date
    /// 同一批写入共享一个 id，用于整批撤销
    var batchID: UUID
    var localIdentifier: String
    var latitude: Double
    var longitude: Double
    var sourceRaw: String
    var confidenceRaw: String
    /// 撤销时用来判断原值是否为空
    var previousHadLocation: Bool

    var source: TagSource {
        TagSource(rawValue: sourceRaw) ?? .track
    }

    init(timestamp: Date = Date(),
         batchID: UUID = UUID(),
         localIdentifier: String,
         latitude: Double,
         longitude: Double,
         sourceRaw: String,
         confidenceRaw: String,
         previousHadLocation: Bool) {
        self.timestamp = timestamp
        self.batchID = batchID
        self.localIdentifier = localIdentifier
        self.latitude = latitude
        self.longitude = longitude
        self.sourceRaw = sourceRaw
        self.confidenceRaw = confidenceRaw
        self.previousHadLocation = previousHadLocation
    }
}

// MARK: - CLVisit 停留区间

/// 一次已经结束的 CLVisit。arrival → departure 本身就是系统给出的「在这个地点停留」
/// 结论；单独存下来，避免之后被中间一条位置不同的 SLC 锚点切断。
@Model
final class VisitRecord {
    var arrival: Date
    var departure: Date
    var latitude: Double
    var longitude: Double
    var horizontalAccuracy: Double

    init(arrival: Date,
         departure: Date,
         latitude: Double,
         longitude: Double,
         horizontalAccuracy: Double) {
        self.arrival = arrival
        self.departure = departure
        self.latitude = latitude
        self.longitude = longitude
        self.horizontalAccuracy = horizontalAccuracy
    }
}

/// 给 Matcher 用的值类型副本。
struct VisitSpan: Sendable, Hashable {
    var start: Date
    var end: Date
    var latitude: Double
    var longitude: Double
    var horizontalAccuracy: Double
}

extension VisitRecord {
    var span: VisitSpan {
        VisitSpan(start: arrival,
                  end: departure,
                  latitude: latitude,
                  longitude: longitude,
                  horizontalAccuracy: horizontalAccuracy)
    }
}

// MARK: - 模型版本

/// V2 新增 `VisitRecord`，只加新模型，不改已有模型的字段，使用轻量迁移。
/// 不要再依赖「建库失败 → 改名备份重建」那条兜底路。
enum GPSFillSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [Anchor.self, TagOperation.self] }
}

enum GPSFillSchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    static var models: [any PersistentModel.Type] { [Anchor.self, TagOperation.self, VisitRecord.self] }
}

enum GPSFillMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [GPSFillSchemaV1.self, GPSFillSchemaV2.self] }
    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: GPSFillSchemaV1.self, toVersion: GPSFillSchemaV2.self)]
    }
}

// MARK: - 持久化容器

/// 数据库到底开在哪，决定了轨迹能不能活过这次启动
enum StorageState: Equatable {
    /// 一切正常
    case normal
    /// 旧库读不了，已把原文件改名备份并新建一个空库
    case rebuilt(backupName: String)
    /// 磁盘库打不开，退化到内存库：写得进去，但重启就没了
    case memoryOnly

    var isProblem: Bool { self != .normal }
}

/// 单例容器：SwiftUI 和后台唤醒的采集器共用同一个库
@MainActor
final class Persistence {

    static let shared = Persistence()

    let container: ModelContainer
    /// 建库异常时不能装没事——轨迹是几个月的积累
    private(set) var state: StorageState = .normal

    var mainContext: ModelContext { container.mainContext }

    private static let schema = Schema(versionedSchema: GPSFillSchemaV2.self)

    private static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        return try ModelContainer(for: schema,
                                  migrationPlan: GPSFillMigrationPlan.self,
                                  configurations: [configuration])
    }

    private init() {
        if let container = try? Self.makeContainer() {
            self.container = container
            return
        }

        // 结构对不上：把旧库改名备份再重建。
        // 绝对不能直接删——里面可能是用户几个月的轨迹。
        let storeURL = URL.applicationSupportDirectory.appending(path: "default.store")
        let stamp = Int(Date().timeIntervalSince1970)
        let backupURL = URL.applicationSupportDirectory.appending(path: "default-backup-\(stamp).store")
        var moved = false
        for suffix in ["", "-shm", "-wal"] {
            let source = URL(filePath: storeURL.path + suffix)
            guard FileManager.default.fileExists(atPath: source.path) else { continue }
            if (try? FileManager.default.moveItem(at: source, to: URL(filePath: backupURL.path + suffix))) != nil {
                moved = true
            }
        }
        if let container = try? Self.makeContainer() {
            self.container = container
            if moved { state = .rebuilt(backupName: backupURL.lastPathComponent) }
        } else {
            self.container = try! Self.makeContainer(inMemory: true)
            state = .memoryOnly
        }
    }
}

// MARK: - 扫描范围

enum ScanRange: String, CaseIterable, Identifiable, Sendable {
    case today
    case week
    case month
    case all

    var id: String { rawValue }

    var label: String {
        switch self {
        case .today: return String(localized: "今天")
        case .week: return String(localized: "7 天")
        case .month: return String(localized: "30 天")
        case .all: return String(localized: "全部")
        }
    }

    var longLabel: String {
        switch self {
        case .today: return String(localized: "今天")
        case .week: return String(localized: "最近 7 天")
        case .month: return String(localized: "最近 30 天")
        case .all: return String(localized: "全部")
        }
    }

    /// 起始时间；nil 表示不限
    func startDate(now: Date = Date()) -> Date? {
        let calendar = Calendar.current
        switch self {
        case .today:
            return calendar.startOfDay(for: now)
        case .week:
            return calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: now))
        case .month:
            return calendar.date(byAdding: .day, value: -30, to: calendar.startOfDay(for: now))
        case .all:
            return nil
        }
    }
}

// MARK: - 采集模式

enum TrackMode: String, CaseIterable, Identifiable, Sendable {
    case saver      // 省电：只收系统坐标
    case standard   // 标准：Wake & Fix
    case precise    // 高精度：连续更新

    var id: String { rawValue }

    var label: String {
        switch self {
        case .saver: return String(localized: "省电")
        case .standard: return String(localized: "标准")
        case .precise: return String(localized: "高精度")
        }
    }

    var detail: String {
        switch self {
        case .saver: return String(localized: "只收系统坐标，几乎不耗电")
        case .standard: return String(localized: "被唤醒时最多定 6 秒，1% 电量以内")
        case .precise: return String(localized: "连续定位，最准，但顶部会有蓝条")
        }
    }
}
