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
        /// 这批实际写成的是哪几个（内存里增量更新用）
        var itemIDs: [String] = []
    }

    /// 已经补过的一条，用于「补全记录」里逐条翻看和单独撤销
    struct TaggedItem: Identifiable, Sendable {
        let localIdentifier: String
        let latitude: Double
        let longitude: Double
        let taggedAt: Date
        var isVideo: Bool = false

        var id: String { localIdentifier }
    }

    /// 要写的一条：哪张、写在哪
    struct Target: Sendable {
        let localIdentifier: String
        let latitude: Double
        let longitude: Double
    }

    @Published private(set) var isWorking = false
    @Published private(set) var lastError: String?
    /// 撤销时被跳过的条数说明（位置被别人改过、照片已删除等）
    @Published private(set) var lastUndoNote: String?
    @Published private(set) var lastBatch: Batch?

    // MARK: - 写入

    /// 每批写多少个。
    /// 一次 performChanges 是原子的，500 个里有一个坏的就全废；
    /// 分小批写，坏的那批只有一小撮失败，其它照常落地。
    private static let chunkSize = 40

    @Published private(set) var lastProgress: (done: Int, total: Int)?

    /// 返回实际写成功的批次；一个都没写成返回 nil
    @discardableResult
    func apply(_ targets: [Target], source: TagSource) async -> Batch? {
        guard !targets.isEmpty, !isWorking else { return nil }
        isWorking = true
        lastError = nil
        lastProgress = (0, targets.count)
        defer {
            isWorking = false
            lastProgress = nil
        }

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
            lastError = String(localized: "这些文件的相册信息里已经有位置了，没有可写的。")
            return nil
        }

        // 免费额度：买断前最多再补 N 张。界面已经拦过，这里是兜底
        let pro = ProStore.shared
        let allowedCount = pro.isPro ? pending.count : min(pending.count, pro.remainingFree)
        guard allowedCount > 0 else {
            lastError = String(localized: "免费额度已经用完（\(pro.freeUsed)/\(pro.freeLimit)），解锁后可继续补。")
            return nil
        }
        let allowed = Array(pending.prefix(allowedCount))
        let cappedByQuota = allowedCount < pending.count
        lastProgress = (0, allowed.count)

        let batchID = UUID()
        var written: [(asset: PHAsset, target: Target)] = []
        var failedChunks = 0
        var firstError: String?

        for chunk in allowed.chunked(into: Self.chunkSize) {
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    for item in chunk {
                        let request = PHAssetChangeRequest(for: item.asset)
                        request.location = CLLocation(latitude: item.target.latitude,
                                                      longitude: item.target.longitude)
                    }
                }
                written.append(contentsOf: chunk)
            } catch {
                failedChunks += 1
                if firstError == nil { firstError = error.localizedDescription }
            }
            lastProgress = (written.count, allowed.count)
        }

        guard !written.isEmpty else {
            lastError = String(localized: "写入失败：\(firstError ?? String(localized: "未知原因"))")
            return nil
        }

        if failedChunks > 0 {
            lastError = String(localized: "有 \(pending.count - written.count) 个没写成（\(firstError ?? String(localized: "未知原因"))），其余 \(written.count) 个已经补上了。")
        }
        if cappedByQuota {
            let note = String(localized: "免费额度只剩 \(allowedCount) 张，本次先补了 \(written.count) 张，解锁后可继续。")
            lastError = lastError.map { $0 + "\n" + note } ?? note
        }

        // 写成功才记账，撤销时按 batchID 回滚
        let context = ModelContext(Persistence.shared.container)
        for item in written {
            context.insert(TagOperation(batchID: batchID,
                                        localIdentifier: item.asset.localIdentifier,
                                        latitude: item.target.latitude,
                                        longitude: item.target.longitude,
                                        sourceRaw: source.rawValue,
                                        confidenceRaw: "",
                                        previousHadLocation: false))
        }
        try? context.save()

        // 用掉免费额度（买断后不计数）
        pro.recordFilled(written.count)

        let batch = Batch(id: batchID,
                          count: written.count,
                          source: source,
                          createdAt: Date(),
                          itemIDs: written.map(\.asset.localIdentifier))
        lastBatch = batch
        return batch
    }

    // MARK: - 撤销

    func undo(batchID: UUID) async -> Int {
        guard !isWorking else { return 0 }
        isWorking = true
        lastError = nil
        lastUndoNote = nil
        defer { isWorking = false }

        let context = ModelContext(Persistence.shared.container)
        let descriptor = FetchDescriptor<TagOperation>(
            predicate: #Predicate { $0.batchID == batchID }
        )
        guard let ops = try? context.fetch(descriptor), !ops.isEmpty else { return 0 }

        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ops.map(\.localIdentifier), options: nil)
        var byID: [String: PHAsset] = [:]
        assets.enumerateObjects { asset, _, _ in byID[asset.localIdentifier] = asset }

        var toClear: [PHAsset] = []
        var toDelete: [TagOperation] = []
        var changed = 0
        var missing = 0

        for op in ops {
            guard let asset = byID[op.localIdentifier] else {
                missing += 1
                toDelete.append(op)          // 照片都删了，记录留着没用
                continue
            }
            guard let current = asset.location else {
                toDelete.append(op)          // 已经被清过了，只收记录
                continue
            }
            if isStillOurs(current, at: op) {
                toClear.append(asset)
                toDelete.append(op)
            } else {
                changed += 1                 // 这个位置后来被别人改过，不能动
            }
        }

        if !toClear.isEmpty {
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    for asset in toClear {
                        PHAssetChangeRequest(for: asset).location = nil
                    }
                }
            } catch {
                lastError = String(localized: "撤销失败：\(error.localizedDescription)")
                return 0
            }
        }

        for op in toDelete {
            context.delete(op)
        }
        try? context.save()

        if lastBatch?.id == batchID {
            lastBatch = nil
        }

        var notes: [String] = []
        if changed > 0 { notes.append(String(localized: "有 \(changed) 个的位置后来被改过，没有动")) }
        if missing > 0 { notes.append(String(localized: "有 \(missing) 个已经不在相册里")) }
        lastUndoNote = notes.isEmpty ? nil : notes.joined(separator: String(localized: "；"))

        return toClear.count
    }

    /// 撤销单条。
    /// 只有「相册里现在这个位置还是我们写的那一个」才清；
    /// 用户后来手动改过的，一律不碰。
    func undoItem(_ localIdentifier: String) async -> Bool {
        guard !isWorking else { return false }
        isWorking = true
        lastError = nil
        lastUndoNote = nil
        defer { isWorking = false }

        let context = ModelContext(Persistence.shared.container)
        let descriptor = FetchDescriptor<TagOperation>(
            predicate: #Predicate { $0.localIdentifier == localIdentifier }
        )
        let ops = (try? context.fetch(descriptor)) ?? []
        guard let op = ops.first else {
            lastError = String(localized: "没有这条补全记录")
            return false
        }

        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        guard let asset = assets.firstObject else {
            for op in ops { context.delete(op) }
            try? context.save()
            lastUndoNote = String(localized: "这张已经不在相册里了，记录已清理")
            return true
        }

        if let current = asset.location {
            guard isStillOurs(current, at: op) else {
                lastError = String(localized: "这个位置后来被改过，没有撤销")
                return false
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest(for: asset).location = nil
                }
            } catch {
                lastError = String(localized: "撤销失败：\(error.localizedDescription)")
                return false
            }
        }

        for op in ops {
            context.delete(op)
        }
        try? context.save()
        return true
    }

    /// 相册里现在的位置，是不是当初我们写进去的那个（允许一点误差）
    private func isStillOurs(_ location: CLLocation, at op: TagOperation) -> Bool {
        let written = CLLocation(latitude: op.latitude, longitude: op.longitude)
        return location.distance(from: written) <= 80
    }

    /// 某一批里都补了哪些
    func items(in batchID: UUID) -> [TaggedItem] {
        let context = ModelContext(Persistence.shared.container)
        let descriptor = FetchDescriptor<TagOperation>(
            predicate: #Predicate { $0.batchID == batchID },
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        guard let ops = try? context.fetch(descriptor) else { return [] }

        // 顺手把「哪些是视频」查出来，缩略图上要显示播放图标
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ops.map(\.localIdentifier), options: nil)
        var videos: Set<String> = []
        assets.enumerateObjects { asset, _, _ in
            if asset.mediaType == .video { videos.insert(asset.localIdentifier) }
        }

        return ops.map {
            TaggedItem(localIdentifier: $0.localIdentifier,
                       latitude: $0.latitude,
                       longitude: $0.longitude,
                       taggedAt: $0.timestamp,
                       isVideo: videos.contains($0.localIdentifier))
        }
    }

    /// 首页用：最近补的一批 + 这几张的缩略图
    func latestBatchSummary(previewLimit: Int = 12) -> (batch: Batch, items: [TaggedItem])? {
        let context = ModelContext(Persistence.shared.container)
        var descriptor = FetchDescriptor<TagOperation>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        descriptor.fetchLimit = 1
        guard let last = (try? context.fetch(descriptor))?.first else { return nil }

        let items = items(in: last.batchID)
        guard !items.isEmpty else { return nil }

        let batch = Batch(id: last.batchID,
                          count: items.count,
                          source: last.source,
                          createdAt: last.timestamp,
                          itemIDs: items.map(\.localIdentifier))
        return (batch, Array(items.prefix(previewLimit)))
    }

    /// 补过的那一张，现在相册里是什么状态（用于确认撤销是否真的生效）
    func currentLocation(of localIdentifier: String) -> CLLocation? {
        PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
            .firstObject?.location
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

    private static var didRunSingleItemTest = false

    /// 造一批补全记录，用于界面核查
    @discardableResult
    func debugSeed(count: Int) async -> Int {
        let assets = PHAsset.fetchAssets(with: .image, options: nil)
        var picked: [String] = []
        assets.enumerateObjects { asset, _, stop in
            if asset.location == nil { picked.append(asset.localIdentifier) }
            if picked.count >= count { stop.pointee = true }
        }
        guard !picked.isEmpty else { return 0 }
        let targets = picked.map {
            Target(localIdentifier: $0, latitude: 30.25901, longitude: 120.13011)
        }
        let batch = await apply(targets, source: .manualPlace)
        return batch?.count ?? 0
    }

    /// 验证「单条撤销」：补两条，只撤一条，看另一条是否还在
    func debugSelfTestSingleItem(writeTo url: URL) async {
        // RootView.task 可能跑两次，这里保证只跑一次
        guard !Self.didRunSingleItemTest else { return }
        Self.didRunSingleItemTest = true

        var lines: [String] = ["start \(Date())"]

        let assets = PHAsset.fetchAssets(with: .image, options: nil)
        var picked: [String] = []
        assets.enumerateObjects { asset, _, stop in
            if asset.location == nil { picked.append(asset.localIdentifier) }
            if picked.count >= 2 { stop.pointee = true }
        }
        guard picked.count == 2 else {
            lines.append("need 2 assets without location, got \(picked.count)")
            try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            return
        }

        let targets = picked.map { Target(localIdentifier: $0, latitude: 30.25901, longitude: 120.13011) }
        let batch = await apply(targets, source: .track)
        lines.append("seed batch=\(batch?.count ?? -1)")

        try? await Task.sleep(nanoseconds: 1_200_000_000)
        lines.append("A after write = \(String(describing: currentLocation(of: picked[0])))")
        lines.append("B after write = \(String(describing: currentLocation(of: picked[1])))")

        let ok = await undoItem(picked[0])
        lines.append("undoItem A ok=\(ok) error=\(lastError ?? "nil")")

        try? await Task.sleep(nanoseconds: 1_200_000_000)
        lines.append("A after undo  = \(String(describing: currentLocation(of: picked[0])))")
        lines.append("B after undo  = \(String(describing: currentLocation(of: picked[1])))  ← 应该还在")
        lines.append("batch items now = \(items(in: batch?.id ?? UUID()).count)")

        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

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

// MARK: - 分块

extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        return stride(from: 0, to: count, by: size).map {
            Array(self[$0..<Swift.min($0 + size, count)])
        }
    }
}
