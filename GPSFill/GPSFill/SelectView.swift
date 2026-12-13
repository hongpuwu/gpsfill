import SwiftUI
import Photos
import UIKit
import SwiftData
import MapKit
import CoreLocation
import AVKit

// MARK: - 列表模式

enum ListMode {
    case locatable      // 能补到位置的
    case unmatched      // 没轨迹的
}

// MARK: - 候选列表

struct SelectView: View {

    let mode: ListMode

    /// 从首页那块「没轨迹」点进来时，把首页当前的扫描范围带下来，
    /// 否则卡片上写着「今天的 2 个」、列表里却是全库几千个，对不上。
    init(mode: ListMode, initialDateRange: ClosedRange<Date>? = nil) {
        self.mode = mode
        _dateRange = State(initialValue: initialDateRange)
    }

    @EnvironmentObject private var library: MediaLibrary
    @EnvironmentObject private var writer: LocationWriter

    @State private var selected: Set<String> = []
    @State private var didAutoSelect = false
    /// 「没轨迹」列表的日期筛选；nil = 全部时间
    @State private var dateRange: ClosedRange<Date>?
    @State private var showingDateRange = false
    @State private var detail: MediaRow?
    @State private var pickingPlace = false
    @State private var toast: Toast?
    @State private var largeConfirm: LargeAction?

    // 分组结果缓存起来：六千多行时每次打勾都重新分组排序会明显卡
    @State private var rows: [MediaRow] = []
    @State private var sections: [DaySection] = []

    /// 一次写太多会分上百批，先提醒一下
    private enum LargeAction: Identifiable {
        case track
        case place
        var id: Int { self == .track ? 0 : 1 }
    }

    private struct DaySection: Identifiable {
        let day: Date
        let rows: [MediaRow]
        var id: Date { day }
    }

    private func reloadRows() {
        let all: [MediaRow]
        switch mode {
        case .locatable:
            all = library.locatable
        case .unmatched:
            // 历史补漏：不受首页扫描范围影响，永远看全库，再按日期收窄
            if let dateRange {
                all = library.allUnmatched.filter { dateRange.contains($0.date) }
            } else {
                all = library.allUnmatched
            }
        }

        rows = all
        sections = Dictionary(grouping: all, by: \.day)
            .map { DaySection(day: $0.key, rows: $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.day > $1.day }

        // 已经不在列表里的勾选要清掉（补完、撤销、日期筛选都可能让它们消失）
        let valid = Set(all.map(\.id))
        if !selected.isSubset(of: valid) {
            selected.formIntersection(valid)
        }
    }

    private var selectedRows: [MediaRow] {
        rows.filter { selected.contains($0.id) }
    }

    var body: some View {
        List {
            header
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 16))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

            if sections.isEmpty {
                emptyState
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            } else {
                ForEach(sections, id: \.day) { section in
                    Section {
                        ForEach(section.rows) { row in
                            rowView(row)
                                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        }
                    } header: {
                        sectionHeader(section.day, rows: section.rows)
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(mode == .locatable ? "能补的" : "没轨迹的")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            bottomBar
        }
        .overlay(alignment: .bottom) {
            if let toast {
                toastView(toast)
                    .padding(.bottom, 90)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: toast?.text)
        .sheet(item: $detail) { row in
            MediaDetailView(row: row)
        }
        .sheet(isPresented: $showingDateRange) {
            DateRangeSheet(initialRange: dateRange,
                           dates: library.allUnmatched.map(\.date)) { picked in
                dateRange = picked
                selected.removeAll()
            }
        }
        .sheet(isPresented: $pickingPlace) {
            PlacePickerView(initialCenter: library.latestAnchorCoordinate,
                            count: selectedRows.count) { picked in
                Task { await applyPlace(picked) }
            }
        }
        // A4：高/中置信默认勾上，但依然要用户点「补全」才写。
        // 用 onChange 而不是 task：扫描是异步的，行可能晚于页面出现。
        .onChange(of: rows.count, initial: true) { _, newValue in
            guard !didAutoSelect, newValue > 0 else { return }
            didAutoSelect = true
            guard mode == .locatable else { return }
            selected = Set(rows.filter { $0.match.confidence.defaultSelected }.map(\.id))
        }
        .confirmationDialog("要写入 \(selected.count) 个文件",
                            isPresented: Binding(get: { largeConfirm != nil },
                                                 set: { if !$0 { largeConfirm = nil } }),
                            titleVisibility: .visible) {
            Button("继续") {
                let action = largeConfirm
                largeConfirm = nil
                switch action {
                case .track: Task { await applyTrackSelection() }
                case .place: pickingPlace = true
                case nil: break
                }
            }
            Button("取消", role: .cancel) { largeConfirm = nil }
        } message: {
            Text("会分成约 \(Int(ceil(Double(selected.count) / 40.0))) 批写入，可能要几分钟，期间别退出 App。")
        }
        .onAppear { reloadRows() }
        .onChange(of: library.revision) { _, _ in reloadRows() }
        .onChange(of: dateRange) { _, _ in reloadRows() }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    // MARK: - 一行

    private func rowView(_ row: MediaRow) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isSelected(row) ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 21))
                .foregroundStyle(isSelected(row) ? Color.accentColor : Color.secondary.opacity(0.5))

            MediaRowView(row: row, dimmed: mode == .unmatched) {
                detail = row
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            toggle(row)
        }
    }

    private func isSelected(_ row: MediaRow) -> Bool {
        selected.contains(row.id)
    }

    private func toggle(_ row: MediaRow) {
        if selected.contains(row.id) {
            selected.remove(row.id)
        } else {
            selected.insert(row.id)
        }
    }

    // MARK: - 分组头

    private func sectionHeader(_ day: Date, rows: [MediaRow]) -> some View {
        HStack {
            Text(SelectView.dayTitle(day))
            Spacer()
            let allSelected = rows.allSatisfy { selected.contains($0.id) }
            Button(allSelected ? "取消本天" : "全选本天") {
                if allSelected {
                    for row in rows { selected.remove(row.id) }
                } else {
                    for row in rows { selected.insert(row.id) }
                }
            }
            .font(.caption)
            .textCase(nil)
        }
    }

    // MARK: - 顶部说明

    @ViewBuilder
    private var header: some View {
        if mode == .locatable {
            HStack(spacing: 16) {
                countPill(color: .green, value: library.matchInfo.high, label: "很可能")
                countPill(color: .orange, value: library.matchInfo.medium, label: "可能")
                Spacer()
                Text(library.range.longLabel)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 4)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    showingDateRange = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar")
                        Text(dateRangeLabel)
                            .lineLimit(1)
                        Spacer()
                        Text("\(rows.count) 个文件")
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)

                if dateRange != nil {
                    Button("清除日期筛选") {
                        dateRange = nil
                    }
                    .font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var dateRangeLabel: String {
        guard let range = dateRange else { return "全部时间" }
        let style = Date.FormatStyle.dateTime.year().month().day()
        return "\(range.lowerBound.formatted(style)) - \(range.upperBound.formatted(style))"
    }

    private func countPill(color: Color, value: Int, label: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text("\(label) \(value)")
                .font(.footnote.weight(.medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(.secondarySystemBackground), in: Capsule())
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: mode == .locatable ? "checkmark.circle" : "clock.badge.questionmark")
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
            Text(mode == .locatable ? "这段时间没有能补的" : "这段时间没有缺位置的")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text(mode == .locatable
                 ? "去拍点照片，或者切到更大的范围看看。"
                 : "范围切到「全部」能看到全部历史遗留。")
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    // MARK: - 底部操作栏

    private var bottomBar: some View {
        VStack(spacing: 0) {
            Divider()

            HStack(spacing: 10) {
                Button {
                    if selected.count == rows.count {
                        selected.removeAll()
                    } else {
                        selected = Set(rows.map(\.id))
                    }
                } label: {
                    Text(selected.count == rows.count && !rows.isEmpty ? "取消全选" : "全选")
                        .font(.footnote)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(rows.isEmpty)

                Spacer(minLength: 0)

                Button {
                    if selected.count > 200 {
                        largeConfirm = .place
                    } else {
                        pickingPlace = true
                    }
                } label: {
                    Label("指定地点", systemImage: "mappin.and.ellipse")
                        .font(.footnote.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(selected.isEmpty || writer.isWorking)

                if mode == .locatable {
                    Button {
                        if selected.count > 200 {
                            largeConfirm = .track
                        } else {
                            Task { await applyTrackSelection() }
                        }
                    } label: {
                        if writer.isWorking {
                            HStack(spacing: 6) {
                                ProgressView().tint(.white)
                                if let p = writer.lastProgress {
                                    Text("\(p.done)/\(p.total)")
                                        .font(.footnote)
                                }
                            }
                        } else {
                            Text("补全 \(selected.count) 个")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(selected.isEmpty || writer.isWorking)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 6)
        }
        .background(.bar)
    }

    // MARK: - 写入：用轨迹建议

    private func applyTrackSelection() async {
        let targets = selectedRows.compactMap { row -> LocationWriter.Target? in
            guard let lat = row.match.latitude, let lon = row.match.longitude else { return nil }
            return LocationWriter.Target(localIdentifier: row.id, latitude: lat, longitude: lon)
        }
        guard !targets.isEmpty else {
            showToast(Toast(text: "选中的文件没有可用的轨迹建议", batchID: nil))
            return
        }

        let batch = await writer.apply(targets, source: .track)
        await report(batch, prefix: "已补全")
    }

    // MARK: - 写入：指定地点

    private func applyPlace(_ picked: PickedPlace) async {
        let ids = selectedRows.map(\.id)
        guard !ids.isEmpty else { return }

        let targets = ids.map {
            LocationWriter.Target(localIdentifier: $0,
                                  latitude: picked.latitude,
                                  longitude: picked.longitude)
        }

        let batch = await writer.apply(targets, source: .manualPlace)
        let count = batch?.count ?? 0
        await report(batch, prefix: batch == nil ? "写入失败" : "已把 \(count) 个补到 \(picked.name)")
    }

    /// 统一处理写入结果：全成功 / 部分成功 / 全失败
    private func report(_ batch: LocationWriter.Batch?, prefix: String) async {
        if let batch {
            selected.removeAll()
            library.handleWritten(ids: batch.itemIDs)
            if let warning = writer.lastError {
                // 部分失败：告诉用户有几个没成，剩下的可以撤销
                showToast(Toast(text: "\(prefix)（\(warning)）", batchID: batch.id))
            } else {
                showToast(Toast(text: prefix, batchID: batch.id))
            }
        } else if let error = writer.lastError {
            showToast(Toast(text: error, batchID: nil))
        }
    }

    // MARK: - 提示条

    private struct Toast: Equatable {
        let text: String
        let batchID: UUID?
    }

    private func showToast(_ value: Toast) {
        toast = value
        guard value.batchID != nil else { return }
        Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if toast == value { toast = nil }
        }
    }

    private func toastView(_ value: Toast) -> some View {
        HStack(spacing: 12) {
            Image(systemName: value.batchID == nil ? "exclamationmark.circle" : "checkmark.circle.fill")
                .foregroundStyle(value.batchID == nil ? .orange : .green)

            Text(value.text)
                .font(.footnote)
                .lineLimit(2)

            Spacer(minLength: 0)

            if let batchID = value.batchID {
                Button("撤销") {
                    Task {
                        let ids = writer.items(in: batchID).map(\.localIdentifier)
                        let count = await writer.undo(batchID: batchID)
                        toast = nil
                        await library.handleUndone(ids: ids)
                        if count > 0 {
                            selected = []
                        }
                        if let note = writer.lastUndoNote ?? writer.lastError {
                            showToast(Toast(text: note, batchID: nil))
                        }
                    }
                }
                .font(.footnote.weight(.semibold))
            } else {
                Button("知道了") { toast = nil }
                    .font(.footnote)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .shadow(radius: 8, y: 2)
    }

    static func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "今天" }
        if calendar.isDateInYesterday(day) { return "昨天" }
        return day.formatted(.dateTime.month().day().weekday(.wide))
    }
}

// MARK: - 一行内容

struct MediaRowView: View {

    let row: MediaRow
    var dimmed = false
    var onTapThumbnail: (() -> Void)?

    @EnvironmentObject private var places: PlaceNameCache

    private var placeText: String? {
        guard let lat = row.match.latitude, let lon = row.match.longitude else { return nil }
        return places.name(latitude: lat, longitude: lon)
    }

    var body: some View {
        HStack(spacing: 12) {
            AssetThumbnail(localIdentifier: row.item.localIdentifier, isVideo: row.item.isVideo)
                .contentShape(Rectangle())
                .onTapGesture {
                    onTapThumbnail?()
                }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(row.date.formatted(date: .omitted, time: .shortened))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(dimmed ? .secondary : .primary)
                    Text(row.item.kindLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                }

                HStack(spacing: 5) {
                    Circle()
                        .fill(confidenceColor)
                        .frame(width: 7, height: 7)
                    Text(placeText ?? (row.match.hasPosition ? "查地名…" : "无轨迹"))
                        .font(.footnote)
                        .foregroundStyle(dimmed ? .tertiary : .secondary)
                        .lineLimit(1)
                }

                if let radius = row.match.radiusText {
                    Text(radius)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer(minLength: 0)
        }
        .opacity(dimmed ? 0.75 : 1)
        .task(id: row.id) {
            if let lat = row.match.latitude, let lon = row.match.longitude {
                places.request(latitude: lat, longitude: lon)
            }
        }
    }

    private var confidenceColor: Color {
        switch row.match.confidence {
        case .high: return .green
        case .medium: return .orange
        case .none: return .gray
        }
    }
}

// MARK: - 缩略图

struct AssetThumbnail: View {

    let localIdentifier: String
    let isVideo: Bool
    var size: CGFloat = 58

    @State private var image: UIImage?

    var body: some View {
        // 先用一个固定尺寸的空视图占位，图片放进 overlay 里排版。
        // 这样再长的图（整屏截图那种 9:19.5）也只能在这个方框内参与布局，
        // 溢出的部分最后由容器级别的 clipShape 统一裁掉——
        // 以前是在 Image 自己身上 clip，长图会把整个行撑破。
        Color.clear
            .frame(width: size, height: size)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: isVideo ? "video" : "photo")
                        .font(.system(size: size * 0.3))
                        .foregroundStyle(.tertiary)
                }
            }
            .background(Color(.tertiarySystemFill))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if isVideo {
                    Image(systemName: "play.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(.black.opacity(0.45), in: Circle())
                        .padding(3)
                }
            }
            .task(id: localIdentifier) {
                guard image == nil else { return }
                image = await ThumbnailLoader.load(id: localIdentifier,
                                                   size: CGSize(width: size * 2, height: size * 2))
            }
    }
}

// MARK: - 缩略图加载

enum ThumbnailLoader {

    private static let manager = PHCachingImageManager()

    private final class Box: @unchecked Sendable {
        var done = false
    }

    static func load(id: String, size: CGSize) async -> UIImage? {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
        guard let asset = assets.firstObject else { return nil }

        return await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = false

            let box = Box()
            manager.requestImage(for: asset,
                                 targetSize: size,
                                 contentMode: .aspectFill,
                                 options: options) { image, info in
                // 先来的是低清预览，跳过等最终那张
                if let degraded = info?[PHImageResultIsDegradedKey] as? Bool, degraded { return }
                DispatchQueue.main.async {
                    guard !box.done else { return }
                    box.done = true
                    continuation.resume(returning: image)
                }
            }
        }
    }
}

// MARK: - 视频播放

/// 详情页里直接能播，而不是只给一张封面
struct AssetVideoPlayer: View {

    let localIdentifier: String

    @State private var player: AVPlayer?

    var body: some View {
        Group {
            if let player {
                VideoPlayer(player: player)
            } else {
                ZStack {
                    Color(.secondarySystemBackground)
                    ProgressView()
                }
            }
        }
        .frame(height: 240)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task(id: localIdentifier) {
            player = nil
            if let item = await VideoLoader.playerItem(for: localIdentifier) {
                player = AVPlayer(playerItem: item)
            }
        }
        .onDisappear {
            player?.pause()
        }
    }
}

enum VideoLoader {

    static func playerItem(for id: String) async -> AVPlayerItem? {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
        guard let asset = assets.firstObject else { return nil }

        return await withCheckedContinuation { continuation in
            let options = PHVideoRequestOptions()
            options.deliveryMode = .automatic
            options.isNetworkAccessAllowed = true

            PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { item, _ in
                continuation.resume(returning: item)
            }
        }
    }
}

// MARK: - 详情

struct MediaDetailView: View {

    let row: MediaRow

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var places: PlaceNameCache
    @EnvironmentObject private var writer: LocationWriter
    @EnvironmentObject private var library: MediaLibrary

    @State private var pickingPlace = false
    @State private var resultText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if row.item.isVideo {
                        AssetVideoPlayer(localIdentifier: row.item.localIdentifier)
                    } else {
                        AssetThumbnail(localIdentifier: row.item.localIdentifier,
                                       isVideo: false,
                                       size: 220)
                    }

                    VStack(spacing: 6) {
                        Text(row.date.formatted(.dateTime.year().month().day().hour().minute()))
                            .font(.headline)
                        Text(row.item.isVideo ? "视频 · \(row.item.kindLabel)" : "照片")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    infoCard
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(isPresented: $pickingPlace) {
                PlacePickerView(initialCenter: nil, count: 1) { picked in
                    Task { await applyPlace(picked) }
                }
            }
        }
    }

    private func applyPlace(_ picked: PickedPlace) async {
        let batch = await writer.apply([LocationWriter.Target(localIdentifier: row.item.localIdentifier,
                                                              latitude: picked.latitude,
                                                              longitude: picked.longitude)],
                                       source: .manualPlace)
        if let batch {
            library.handleWritten(ids: batch.itemIDs)
            resultText = "已补到「\(picked.name)」"
        } else {
            resultText = writer.lastError ?? "写入失败"
        }
    }

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Circle()
                    .fill(color)
                    .frame(width: 10, height: 10)
                Text(row.match.confidence.label)
                    .font(.headline)
                Spacer()
                if let radius = row.match.radiusText {
                    Text(radius)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if let lat = row.match.latitude, let lon = row.match.longitude {
                infoLine("地点", places.name(latitude: lat, longitude: lon) ?? "查地名…")
                infoLine("坐标", String(format: "%.5f, %.5f", lat, lon))
                    .task {
                        places.request(latitude: lat, longitude: lon)
                    }
            } else {
                infoLine("地点", "没有可用的轨迹")
            }

            infoLine("依据", row.match.note)

            Button {
                pickingPlace = true
            } label: {
                Label("用指定地点补这张", systemImage: "mappin.and.ellipse")
                    .font(.footnote.weight(.medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(writer.isWorking)

            if let resultText {
                Text(resultText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func infoLine(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .leading)
            Text(value)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var color: Color {
        switch row.match.confidence {
        case .high: return .green
        case .medium: return .orange
        case .none: return .gray
        }
    }
}

// MARK: - 轨迹明细

struct TrackLogView: View {

    enum ViewMode: String, CaseIterable, Identifiable {
        case list
        case map

        var id: String { rawValue }
        var label: String { self == .map ? "路线图" : "列表" }
    }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var places: PlaceNameCache
    @ObservedObject private var recorder = TrackRecorder.shared

    /// 新的在前（列表用），画线时反过来
    @State private var anchors: [AnchorPoint] = []
    @State private var mode: ViewMode = .list
    @State private var camera: MapCameraPosition = .automatic
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if anchors.isEmpty {
                    emptyState
                } else {
                    modePicker
                    stats
                    if mode == .map {
                        routeMap
                    } else {
                        anchorList
                    }
                }
            }
            .navigationTitle("轨迹明细")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空", role: .destructive) {
                        showClearConfirm = true
                    }
                    .disabled(anchors.isEmpty)
                }
            }
            .confirmationDialog("清空全部轨迹？", isPresented: $showClearConfirm, titleVisibility: .visible) {
                Button("清空", role: .destructive) {
                    clearAll()
                }
            } message: {
                Text("清空后已经补全的位置不受影响，但不能再用轨迹补新的。")
            }
            .task {
                load()
                if let region = trackRegion {
                    camera = .region(region)
                }
                #if DEBUG
                if ProcessInfo.processInfo.environment["GPSFILL_TRACK_MAP"] == "1" {
                    mode = .map
                }
                #endif
            }
        }
    }

    // MARK: - 选择视图

    private var modePicker: some View {
        Picker("视图", selection: $mode) {
            ForEach(ViewMode.allCases) { mode in
                Text(mode.label).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var stats: some View {
        HStack(spacing: 6) {
            Text("\(anchors.count) 个点")
            Text("·")
            Text("\(dayCount) 天")
            Text("·")
            Text("最近 \(lastFixText)")
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    // MARK: - 路线图

    private var routeMap: some View {
        Map(position: $camera) {
            // 中间空太久就断开，免得跨省画出一条直线
            ForEach(Array(legs.enumerated()), id: \.offset) { _, leg in
                MapPolyline(coordinates: leg)
                    .stroke(Color.accentColor.opacity(0.8),
                            style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }

            if let first = ordered.first {
                Annotation("", coordinate: first.coordinate) {
                    endpoint(.green, label: "起点")
                }
            }
            if let last = ordered.last, ordered.count > 1 {
                Annotation("", coordinate: last.coordinate) {
                    endpoint(.red, label: "最近")
                }
            }
            if let last = ordered.last {
                // 最近一次单独标个圈，一眼看到现在在哪
                MapCircle(center: last.coordinate, radius: max(last.horizontalAccuracy, 30))
                    .foregroundStyle(Color.accentColor.opacity(0.15))
                    .stroke(Color.accentColor.opacity(0.4), lineWidth: 1)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
    }

    private func endpoint(_ color: Color, label: String) -> some View {
        VStack(spacing: 2) {
            Circle()
                .fill(color)
                .frame(width: 12, height: 12)
                .overlay(Circle().stroke(.white, lineWidth: 2))
                .shadow(radius: 2)

            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(.thinMaterial, in: Capsule())
        }
    }

    // MARK: - 列表

    private var anchorList: some View {
        List {
            ForEach(dayGroups, id: \.day) { group in
                Section {
                    ForEach(group.items) { anchor in
                        anchorRow(anchor)
                    }
                } header: {
                    HStack {
                        Text(SelectView.dayTitle(group.day))
                        Spacer()
                        Text("\(group.items.count) 个")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .textCase(nil)
                }
            }
        }
        .listStyle(.plain)
    }

    private func anchorRow(_ anchor: AnchorPoint) -> some View {
        HStack(spacing: 12) {
            VStack(spacing: 2) {
                Text(anchor.timestamp.formatted(date: .omitted, time: .shortened))
                    .font(.subheadline.weight(.medium))
                Text(anchor.timestamp.formatted(.dateTime.month().day()))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .frame(width: 60, alignment: .leading)

            VStack(alignment: .leading, spacing: 3) {
                Text(places.name(latitude: anchor.latitude, longitude: anchor.longitude) ?? "查地名…")
                    .font(.footnote)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(anchor.source.label)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("±\(Int(anchor.horizontalAccuracy.rounded()))m")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer()
        }
        .task(id: anchor.id) {
            places.request(latitude: anchor.latitude, longitude: anchor.longitude)
        }
    }

    // MARK: - 空状态

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                .font(.system(size: 36))
                .foregroundStyle(.tertiary)
            Text("还没有记录到位置")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text("带着手机走一段路，回来再看。")
                .font(.footnote)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 60)
    }

    // MARK: - 数据

    /// 旧 → 新
    private var ordered: [AnchorPoint] {
        anchors.reversed()
    }

    private var legs: [[CLLocationCoordinate2D]] {
        var result: [[CLLocationCoordinate2D]] = []
        var current: [CLLocationCoordinate2D] = []
        var previous: AnchorPoint?

        for anchor in ordered {
            if let previous,
               anchor.timestamp.timeIntervalSince(previous.timestamp) > 45 * 60 {
                if current.count > 1 { result.append(current) }
                current = []
            }
            current.append(anchor.coordinate)
            previous = anchor
        }
        if current.count > 1 { result.append(current) }
        return result
    }

    private var trackRegion: MKCoordinateRegion? {
        guard let first = ordered.first else { return nil }
        var minLat = first.latitude, maxLat = first.latitude
        var minLon = first.longitude, maxLon = first.longitude
        for anchor in ordered {
            minLat = min(minLat, anchor.latitude)
            maxLat = max(maxLat, anchor.latitude)
            minLon = min(minLon, anchor.longitude)
            maxLon = max(maxLon, anchor.longitude)
        }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2,
                                            longitude: (minLon + maxLon) / 2)
        // 轨迹范围很小时也留一点街道级上下文，别贴到看不出在哪
        let span = MKCoordinateSpan(latitudeDelta: max((maxLat - minLat) * 1.6, 0.012),
                                    longitudeDelta: max((maxLon - minLon) * 1.6, 0.012))
        return MKCoordinateRegion(center: center, span: span)
    }

    private var dayCount: Int {
        Set(anchors.map { Calendar.current.startOfDay(for: $0.timestamp) }).count
    }

    private var lastFixText: String {
        guard let date = anchors.first?.timestamp else { return "—" }
        let gap = Date().timeIntervalSince(date)
        if gap < 60 { return "刚刚" }
        if gap < 3600 { return "\(Int(gap / 60)) 分钟前" }
        if gap < 86400 { return "\(Int(gap / 3600)) 小时前" }
        return "\(Int(gap / 86400)) 天前"
    }

    private struct DayGroup: Identifiable {
        let day: Date
        let items: [AnchorPoint]
        var id: Date { day }
    }

    private var dayGroups: [DayGroup] {
        Dictionary(grouping: anchors) { Calendar.current.startOfDay(for: $0.timestamp) }
            .map { DayGroup(day: $0.key, items: $0.value.sorted { $0.timestamp > $1.timestamp }) }
            .sorted { $0.day > $1.day }
    }

    private func load() {
        let context = Persistence.shared.mainContext
        let descriptor = FetchDescriptor<Anchor>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        let all = (try? context.fetch(descriptor)) ?? []
        anchors = all.prefix(200).map(\.point)
    }

    private func clearAll() {
        let context = Persistence.shared.mainContext
        let all = (try? context.fetch(FetchDescriptor<Anchor>())) ?? []
        for anchor in all {
            context.delete(anchor)
        }
        try? context.save()
        anchors = []
        recorder.refreshStats()
    }
}

// MARK: - 日期范围筛选

/// 历史文件动辄几千个、跨好几年。先按日期收窄到「某一次出行」，
/// 再勾选、再指定地点，才不会变成把三年照片都塞进同一个地方。
struct DateRangeSheet: View {

    /// 只需要日期，用来算边界和预览数量（候选可以是文件，也可以是批次）
    let dates: [Date]
    let onApply: (ClosedRange<Date>?) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var from: Date
    @State private var to: Date
    private let bounds: ClosedRange<Date>

    private struct Preset: Identifiable {
        let id = UUID()
        let title: String
        let days: Int
    }

    private let presets = [
        Preset(title: "最近 7 天", days: 7),
        Preset(title: "最近 30 天", days: 30),
        Preset(title: "最近 3 个月", days: 90)
    ]

    init(initialRange: ClosedRange<Date>?,
         dates: [Date],
         onApply: @escaping (ClosedRange<Date>?) -> Void) {
        self.dates = dates
        self.onApply = onApply

        let valid = dates.filter { $0 > .distantPast }
        let earliest = valid.min() ?? Date()
        let latest = valid.max() ?? Date()
        let upper = max(latest, earliest.addingTimeInterval(86_400))
        self.bounds = earliest...upper

        if let initialRange {
            _from = State(initialValue: max(initialRange.lowerBound, earliest))
            _to = State(initialValue: min(initialRange.upperBound, upper))
        } else {
            let start = Calendar.current.date(byAdding: .day, value: -30, to: latest) ?? earliest
            _from = State(initialValue: max(start, earliest))
            _to = State(initialValue: latest)
        }
    }

    // MARK: - 计算

    /// 把 from/to 对齐到「整天」，避免早上拍的被 00:00 切掉
    private func dayRange(_ start: Date, _ end: Date) -> ClosedRange<Date> {
        let calendar = Calendar.current
        let lower = calendar.startOfDay(for: min(start, end))
        let upperDay = calendar.startOfDay(for: max(start, end))
        let upper = calendar.date(byAdding: .day, value: 1, to: upperDay)?.addingTimeInterval(-1) ?? upperDay
        return lower...upper
    }

    private var currentRange: ClosedRange<Date> {
        dayRange(from, to)
    }

    private func count(in range: ClosedRange<Date>) -> Int {
        dates.filter { range.contains($0) }.count
    }

    private var matchedCount: Int { count(in: currentRange) }

    private func presetRange(_ preset: Preset) -> ClosedRange<Date> {
        let end = bounds.upperBound
        let start = Calendar.current.date(byAdding: .day, value: -preset.days, to: end) ?? bounds.lowerBound
        return dayRange(max(start, bounds.lowerBound), end)
    }

    // MARK: - 界面

    var body: some View {
        NavigationStack {
            List {
                Section {
                    DatePicker("从", selection: $from, in: bounds.lowerBound...max(bounds.lowerBound, to),
                               displayedComponents: .date)
                    DatePicker("到", selection: $to, in: min(from, to)...bounds.upperBound,
                               displayedComponents: .date)
                } header: {
                    Text("日期范围")
                } footer: {
                    Text("这些没轨迹的文件，拍摄时间从 \(spanText)。")
                }

                Section("快速选") {
                    ForEach(presets) { preset in
                        let range = presetRange(preset)
                        Button {
                            from = range.lowerBound
                            to = range.upperBound
                        } label: {
                            HStack {
                                Text(preset.title)
                                Spacer()
                                Text("\(count(in: range)) 个")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .disabled(count(in: range) == 0)
                    }
                }

                Section {
                    HStack {
                        Text("这个范围里")
                        Spacer()
                        Text("\(matchedCount) 个文件")
                            .fontWeight(.semibold)
                    }
                    if matchedCount == 0 {
                        Text("这几天没有没轨迹的文件，换个范围。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("按日期筛选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("应用") {
                        onApply(matchedCount == dates.count ? nil : currentRange)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(matchedCount == 0)
                }
            }
        }
    }

    private var spanText: String {
        let valid = dates.filter { $0 > .distantPast }
        guard let first = valid.min(), let last = valid.max() else { return "空" }
        let style = Date.FormatStyle.dateTime.year().month().day()
        return "\(first.formatted(style)) 到 \(last.formatted(style))"
    }
}
