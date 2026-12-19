import SwiftUI
import Photos

// MARK: - 详情

struct MediaDetailView: View {

    let row: MediaRow

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var places: PlaceNameCache
    @EnvironmentObject private var writer: LocationWriter
    @EnvironmentObject private var library: MediaLibrary
    @ObservedObject private var pro = ProStore.shared

    @State private var pickingPlace = false
    @State private var showPaywall = false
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
                        Text(row.item.isVideo
                             ? String(localized: "视频 · \(row.item.kindLabel)")
                             : String(localized: "照片"))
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
                PlacePickerView(initialCenter: library.latestAnchorCoordinate, count: 1) { picked in
                    Task { await applyPlace(picked) }
                }
            }
            .sheet(isPresented: $showPaywall) {
                PaywallView(requested: 1)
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
            resultText = String(localized: "已补到「\(picked.name)」")
        } else {
            resultText = writer.lastError ?? String(localized: "写入失败")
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
                infoLine(String(localized: "地点"), places.name(latitude: lat, longitude: lon) ?? String(localized: "查地名…"))
                infoLine(String(localized: "坐标"), String(format: "%.5f, %.5f", lat, lon))
                    .task {
                        places.request(latitude: lat, longitude: lon)
                    }
            } else {
                infoLine(String(localized: "地点"), String(localized: "没有可用的位置"))
            }

                infoLine(String(localized: "依据"), row.match.note)

            Button {
                pickingPlace = true
            } label: {
                Label(String(localized: "用指定地点补这张"), systemImage: "mappin.and.ellipse")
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
