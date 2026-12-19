import SwiftUI
import MapKit

/// 时间校准：整体平移照片时间，在地图上预览这一天的匹配结果。
struct TimeOffsetView: View {

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: MediaLibrary

    @State private var draftMinutes: Int
    @State private var day: Date
    @State private var preview = MatchPreview()
    @State private var isLoading = true
    @State private var isApplying = false
    @State private var camera: MapCameraPosition = .automatic
    @State private var selectedPhoto: MediaRow?

    init(day: Date, minutes: Int) {
        _draftMinutes = State(initialValue: TimeOffset.clamped(minutes))
        _day = State(initialValue: Calendar.current.startOfDay(for: day))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                topBar
                map
                if !preview.rows.isEmpty {
                    photoStrip
                }
                controls
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("时间校准")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .disabled(isApplying)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        apply()
                    } label: {
                        if isApplying {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("应用").fontWeight(.semibold)
                        }
                    }
                    .disabled(isApplying)
                }
            }
            .task(id: request) {
                await loadPreview()
            }
            .sheet(item: $selectedPhoto) { row in
                TimeOffsetPhotoPreview(row: row, offsetMinutes: draftMinutes)
            }
            .onAppear {
                if case .automatic = camera, let center = library.latestAnchorCoordinate {
                    camera = .region(MKCoordinateRegion(center: center,
                                                        latitudinalMeters: 8_000,
                                                        longitudinalMeters: 8_000))
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
    }

    // MARK: - 顶部

    private var topBar: some View {
        HStack(spacing: 10) {
            DatePicker("预览日期", selection: $day, displayedComponents: .date)
                .font(.subheadline)

            Spacer(minLength: 0)

            if isLoading {
                ProgressView().controlSize(.small)
            } else if preview.totalCount > 0 {
                HStack(spacing: 10) {
                    if preview.highCount > 0 {
                        legend(.green, "很可能", preview.highCount)
                    }
                    if preview.mediumCount > 0 {
                        legend(.orange, "可能", preview.mediumCount)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func legend(_ color: Color, _ title: LocalizedStringKey, _ count: Int) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title)
            Text("\(count)")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    // MARK: - 地图

    private var map: some View {
        Map(position: $camera) {
            ForEach(preview.pins) { pin in
                Annotation("", coordinate: pin.coordinate) {
                    Circle()
                        .fill(pin.confidence == .high ? Color.green : Color.orange)
                        .frame(width: 10, height: 10)
                        .overlay(Circle().stroke(.white, lineWidth: 1.5))
                        .shadow(radius: 1.5)
                }
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .overlay {
            if isLoading {
                loadingOverlay
            } else if preview.totalCount == 0 {
                emptyOverlay("这一天没有缺位置的照片")
            } else if preview.pins.isEmpty {
                emptyOverlay("这个偏移下没有匹配结果")
            }
        }
        .frame(minHeight: 200, maxHeight: .infinity)
    }

    private var loadingOverlay: some View {
        VStack(spacing: 8) {
            ProgressView()
            Text("正在计算…")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func emptyOverlay(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .padding(16)
    }

    // MARK: - 照片预览

    private var photoStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("照片预览")
                    .font(.footnote.weight(.semibold))
                Spacer()
                Text("点开看大图")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(preview.rows) { row in
                        Button {
                            selectedPhoto = row
                        } label: {
                            VStack(spacing: 4) {
                                ZStack(alignment: .bottomTrailing) {
                                    AssetThumbnail(localIdentifier: row.id,
                                                   isVideo: row.item.isVideo,
                                                   size: 54)
                                    Circle()
                                        .fill(confidenceColor(row.match.confidence))
                                        .frame(width: 10, height: 10)
                                        .overlay(Circle().stroke(.white, lineWidth: 1.5))
                                        .padding(3)
                                }
                                Text(row.date.formatted(date: .omitted, time: .shortened))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(row.date.formatted(.dateTime.year().month().day().hour().minute())))
                    }
                }
                .padding(.horizontal, 16)
            }
            .frame(height: 72)
        }
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.bar)
        .overlay(alignment: .top) {
            Divider()
        }
        .disabled(isLoading)
        .opacity(isLoading ? 0.6 : 1)
    }

    private func confidenceColor(_ confidence: Confidence) -> Color {
        switch confidence {
        case .high: return .green
        case .medium: return .orange
        case .none: return .gray
        }
    }

    // MARK: - 底部控制

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("照片时间偏移")
                    .font(.subheadline)
                Spacer(minLength: 0)
                Text(TimeOffset.text(draftMinutes))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                if draftMinutes != 0 {
                    Button {
                        draftMinutes = 0
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("不偏移")
                }
            }

            HStack(spacing: 6) {
                adjustButton("−1 小时", delta: -60)
                adjustButton("−5 分钟", delta: -5)
                Spacer(minLength: 0)
                adjustButton("+5 分钟", delta: 5)
                adjustButton("+1 小时", delta: 60)
            }

            HStack(spacing: 8) {
                Text("分钟微调")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Stepper("分钟微调", value: $draftMinutes,
                        in: -TimeOffset.limitMinutes...TimeOffset.limitMinutes,
                        step: 1)
                    .labelsHidden()
                    .controlSize(.small)
            }

            Text("只影响缺位置照片的匹配；参考照片、轨迹和文件里的拍摄时间都不变。应用后全局生效，地图只预览所选日期。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func adjustButton(_ title: LocalizedStringKey, delta: Int) -> some View {
        Button {
            draftMinutes = TimeOffset.clamped(draftMinutes + delta)
        } label: {
            Text(title)
                .font(.footnote.weight(.medium))
                .monospacedDigit()
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(
            (delta < 0 && draftMinutes <= -TimeOffset.limitMinutes)
                || (delta > 0 && draftMinutes >= TimeOffset.limitMinutes)
        )
    }

    // MARK: - 计算 / 应用

    private struct Request: Hashable {
        let day: Date
        let offset: Int
        let revision: Int
    }

    private var request: Request {
        Request(day: Calendar.current.startOfDay(for: day),
                offset: draftMinutes,
                revision: library.revision)
    }

    private func loadPreview() async {
        let day = day
        let offset = draftMinutes
        isLoading = true
        let result = await library.preview(day: day, offsetMinutes: offset)
        guard !Task.isCancelled else { return }
        preview = result
        isLoading = false
        fitCamera(to: result.pins)

        #if DEBUG
        // 命令行没法点缩略图，用它直接打开第一张能匹配到的照片预览
        if ProcessInfo.processInfo.environment["GPSFILL_DEBUG_PHOTO_PREVIEW"] == "1",
           selectedPhoto == nil,
           let row = result.rows.first(where: { $0.match.hasPosition }) ?? result.rows.first {
            selectedPhoto = row
        }
        #endif
    }

    private func fitCamera(to pins: [MatchPreview.Pin]) {
        guard let first = pins.first else { return }
        var minLat = first.latitude, maxLat = first.latitude
        var minLon = first.longitude, maxLon = first.longitude
        for pin in pins.dropFirst() {
            minLat = min(minLat, pin.latitude)
            maxLat = max(maxLat, pin.latitude)
            minLon = min(minLon, pin.longitude)
            maxLon = max(maxLon, pin.longitude)
        }

        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2,
                                            longitude: (minLon + maxLon) / 2)
        let latSpan = max((maxLat - minLat) * 1.4, 0.01)
        let lonSpan = max((maxLon - minLon) * 1.4, 0.01)
        withAnimation(.easeInOut(duration: 0.25)) {
            camera = .region(MKCoordinateRegion(center: center,
                                                span: MKCoordinateSpan(latitudeDelta: latSpan,
                                                                       longitudeDelta: lonSpan)))
        }
    }

    private func apply() {
        guard !isApplying else { return }
        isApplying = true
        Task {
            await library.setTimeOffset(draftMinutes)
            dismiss()
        }
    }
}
