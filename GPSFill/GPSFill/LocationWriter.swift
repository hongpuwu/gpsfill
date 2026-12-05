import Foundation
import Photos
import CoreLocation
import SwiftData

/// 真正把位置写进相册的那个东西。
///
/// 只碰 `PHAsset.location`（数据库层），照片和视频的文件字节一个都不动。
/// 每次写入都记一条 `TagOperation`，按批次撤销。
@MainActor
final class LocationWriter: ObservableObject {

    struct Batch: Identifiable {
        let id: UUID
        let count: Int
        let source: TagSource
        let createdAt: Date
    }

    /// 要写的一条：哪张、写在哪
    struct Target: Sendable {
        let localIdentifier: String
        let latitude: Double
        let longitude: Double
    }

    @Published private(set) var isWorking = false
    @Published private(set) var lastError: String?
    @Published private(set) var lastBatch: Batch?

    // MARK: - 写入

    /// 返回实际写成功的数量
    @discardableResult
    func apply(_ targets: [Target], source: TagSource) async -> Batch? {
        guard !targets.isEmpty, !isWorking else { return nil }
        isWorking = true
        lastError = nil
        defer { isWorking = false }

        // 用 reduce 而不是 Dictionary(uniqueKeysWithValues:)：万一有重复 id 不该崩
        let byID = targets.reduce(into: [String: Target]()) { $0[$1.localIdentifier] = $1 }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: Array(byID.keys), options: nil)

        // 只写缺位置的（D4：已带 GPS 一律不动）
        var pending: [(asset: PHAsset, target: Target)] = []
        assets.enumerateObjects { asset, _, _ in
            guard asset.location == nil, let target = byID[asset.localIdentifier] else { return }
            pending.append((asset, target))
        }

        guard !pending.isEmpty else {
            lastError = "这些文件的相册信息里已经有位置了，没有可写的。"
            return nil
        }

        let batchID = UUID()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for item in pending {
                    let request = PHAssetChangeRequest(for: item.asset)
                    request.location = CLLocation(latitude: item.target.latitude,
                                                  longitude: item.target.longitude)
                }
            }
        } catch {
            lastError = "写入失败：\(error.localizedDescription)"
            return nil
        }

        // 写成功才记账，撤销时按 batchID 整批回滚
        let context = ModelContext(Persistence.shared.container)
        for item in pending {
            context.insert(TagOperation(batchID: batchID,
                                        localIdentifier: item.asset.localIdentifier,
                                        latitude: item.target.latitude,
                                        longitude: item.target.longitude,
                                        sourceRaw: source.rawValue,
                                        confidenceRaw: "",
                                        previousHadLocation: false))
        }
        try? context.save()

        let batch = Batch(id: batchID, count: pending.count, source: source, createdAt: Date())
        lastBatch = batch
        return batch
    }

    // MARK: - 撤销

    func undo(batchID: UUID) async -> Int {
        guard !isWorking else { return 0 }
        isWorking = true
        lastError = nil
        defer { isWorking = false }

        let context = ModelContext(Persistence.shared.container)
        let descriptor = FetchDescriptor<TagOperation>(
            predicate: #Predicate { $0.batchID == batchID }
        )
        guard let ops = try? context.fetch(descriptor), !ops.isEmpty else { return 0 }

        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ops.map(\.localIdentifier), options: nil)
        var targets: [PHAsset] = []
        assets.enumerateObjects { asset, _, _ in
            targets.append(asset)
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                for asset in targets {
                    PHAssetChangeRequest(for: asset).location = nil
                }
            }
        } catch {
            lastError = "撤销失败：\(error.localizedDescription)"
            return 0
        }

        for op in ops {
            context.delete(op)
        }
        try? context.save()

        if lastBatch?.id == batchID {
            lastBatch = nil
        }
        return targets.count
    }

    // MARK: - 记录查询

    /// 所有批次，最新的在前
    func batches() -> [Batch] {
        let context = ModelContext(Persistence.shared.container)
        let descriptor = FetchDescriptor<TagOperation>(
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        guard let ops = try? context.fetch(descriptor) else { return [] }

        var order: [UUID] = []
        var counts: [UUID: Int] = [:]
        var sources: [UUID: TagSource] = [:]
        var times: [UUID: Date] = [:]

        for op in ops {
            if counts[op.batchID] == nil {
                order.append(op.batchID)
                sources[op.batchID] = op.source
                times[op.batchID] = op.timestamp
            }
            counts[op.batchID, default: 0] += 1
        }

        return order.map { id in
            Batch(id: id,
                  count: counts[id] ?? 0,
                  source: sources[id] ?? .track,
                  createdAt: times[id] ?? Date())
        }
    }

    var totalTagged: Int {
        let context = ModelContext(Persistence.shared.container)
        return (try? context.fetchCount(FetchDescriptor<TagOperation>())) ?? 0
    }
}

#if DEBUG
extension LocationWriter {

    /// 真机/模拟器上验证「写入后能读回」「置 nil 能清掉」这两件事
    func debugSelfTest(writeTo url: URL) async {
        var lines: [String] = []
        lines.append("start \(Date())")

        let assets = PHAsset.fetchAssets(with: .image, options: nil)
        var candidate: PHAsset?
        assets.enumerateObjects { asset, _, stop in
            if asset.location == nil {
                candidate = asset
                stop.pointee = true
            }
        }

        guard let asset = candidate else {
            lines.append("no asset without location")
            try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            return
        }

        lines.append("asset \(asset.localIdentifier)")
        lines.append("before location=\(String(describing: asset.location))")

        let batch = await apply([Target(localIdentifier: asset.localIdentifier,
                                        latitude: 30.25901,
                                        longitude: 120.13011)],
                                source: .manualPlace)
        lines.append("apply batch=\(String(describing: batch?.count)) error=\(lastError ?? "nil")")

        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let afterWrite = PHAsset.fetchAssets(withLocalIdentifiers: [asset.localIdentifier], options: nil)
        let written = afterWrite.firstObject
        lines.append("after write location=\(String(describing: written?.location?.coordinate))")

        if let batch {
            let undone = await undo(batchID: batch.id)
            lines.append("undo count=\(undone) error=\(lastError ?? "nil")")
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            let afterUndo = PHAsset.fetchAssets(withLocalIdentifiers: [asset.localIdentifier], options: nil)
            lines.append("after undo location=\(String(describing: afterUndo.firstObject?.location))")
        }

        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
#endif
