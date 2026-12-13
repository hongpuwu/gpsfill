import SwiftUI
import SwiftData
import MapKit
import CoreLocation
import Photos

// MARK: - 轨迹明细

struct TrackLogView: View {

    enum ViewMode: String, CaseIterable, Identifiable {
        case list
        case map

        var id: String { rawValue }
        var label: String {
            self == .map ? String(localized: "路线图") : String(localized: "列表")
        }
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
            endpoint(.green, label: String(localized: "起点"))
                }
            }
            if let last = ordered.last, ordered.count > 1 {
                Annotation("", coordinate: last.coordinate) {
            endpoint(.red, label: String(localized: "最近"))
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
            Text(places.name(latitude: anchor.latitude, longitude: anchor.longitude) ?? String(localized: "查地名…"))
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
        if gap < 60 { return String(localized: "刚刚") }
        if gap < 3600 { return String(localized: "\(Int(gap / 60)) 分钟前") }
        if gap < 86400 { return String(localized: "\(Int(gap / 3600)) 小时前") }
        return String(localized: "\(Int(gap / 86400)) 天前")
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
