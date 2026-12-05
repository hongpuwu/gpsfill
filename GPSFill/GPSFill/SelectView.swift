import SwiftUI
import Photos
import UIKit
import SwiftData

// MARK: - 列表模式

enum ListMode {
    case locatable      // 能补到位置的
    case unmatched      // 没轨迹的
}

// MARK: - 候选列表

struct SelectView: View {

    let mode: ListMode

    @EnvironmentObject private var library: MediaLibrary
    @EnvironmentObject private var places: PlaceNameCache

    @State private var detail: MediaRow?

    private var rows: [MediaRow] {
        mode == .locatable ? library.locatable : library.unmatched
    }

    private var sections: [(day: Date, rows: [MediaRow])] {
        let grouped = Dictionary(grouping: rows, by: \.day)
        return grouped
            .map { (day: $0.key, rows: $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.day > $1.day }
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
                            Button {
                                detail = row
                            } label: {
                                MediaRowView(row: row, dimmed: mode == .unmatched)
                            }
                            .buttonStyle(.plain)
                            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        }
                    } header: {
                        Text(Self.dayTitle(section.day))
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(mode == .locatable ? "能补的" : "没轨迹的")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $detail) { row in
            MediaDetailView(row: row)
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
            VStack(alignment: .leading, spacing: 6) {
                Text("这些文件的拍摄时间里，App 没有记录过位置")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("轨迹只从装好 App 那天开始记。更早的文件要等 M3 的「按时间段指定地点」。")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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
            Text(mode == .locatable ? "这段时间没有能补的" : "这段时间没有没轨迹的")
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

    static func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "今天" }
        if calendar.isDateInYesterday(day) { return "昨天" }
        return day.formatted(.dateTime.month().day().weekday(.wide))
    }
}

// MARK: - 一行

struct MediaRowView: View {

    let row: MediaRow
    var dimmed = false

    @EnvironmentObject private var places: PlaceNameCache

    private var placeText: String? {
        guard let lat = row.match.latitude, let lon = row.match.longitude else { return nil }
        return places.name(latitude: lat, longitude: lon)
    }

    var body: some View {
        HStack(spacing: 12) {
            AssetThumbnail(localIdentifier: row.item.localIdentifier, isVideo: row.item.isVideo)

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

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.quaternary)
        }
        .opacity(dimmed ? 0.65 : 1)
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
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(.tertiarySystemFill))

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                Image(systemName: isVideo ? "video" : "photo")
                    .font(.system(size: size * 0.3))
                    .foregroundStyle(.tertiary)
            }

            if isVideo {
                Image(systemName: "play.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.white)
                    .padding(4)
                    .background(.black.opacity(0.45), in: Circle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(3)
            }
        }
        .frame(width: size, height: size)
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

// MARK: - 详情

struct MediaDetailView: View {

    let row: MediaRow

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var places: PlaceNameCache

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    AssetThumbnail(localIdentifier: row.item.localIdentifier,
                                   isVideo: row.item.isVideo,
                                   size: 220)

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
                row_("地点", places.name(latitude: lat, longitude: lon) ?? "查地名…")
                row_("坐标", String(format: "%.5f, %.5f", lat, lon))
                .task {
                    places.request(latitude: lat, longitude: lon)
                }
            } else {
                row_("地点", "没有可用的轨迹")
            }

            row_("依据", row.match.note)

            Divider()

            Text("M1 只读预览。写入功能在 M2。")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func row_(_ title: String, _ value: String) -> some View {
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

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var places: PlaceNameCache
    @ObservedObject private var recorder = TrackRecorder.shared

    @State private var anchors: [AnchorPoint] = []
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            List {
                if anchors.isEmpty {
                    VStack(spacing: 8) {
                        Text("还没有记录到位置")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                        Text("带着手机走一段路，回来再看。系统会在移动约 500 米或进出常去地点时叫醒 App。")
                            .font(.footnote)
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                    .listRowSeparator(.hidden)
                } else {
                    Section("最近 200 个") {
                        ForEach(anchors) { anchor in
                            anchorRow(anchor)
                        }
                    }
                }
            }
            .listStyle(.plain)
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
            }
        }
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
