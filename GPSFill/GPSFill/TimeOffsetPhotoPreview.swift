import SwiftUI
import Photos
import UIKit

/// 时间校准里点开一张照片：看原图，以及按当前偏移算出来的时间和匹配结果。
struct TimeOffsetPhotoPreview: View {

    let row: MediaRow
    let offsetMinutes: Int

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var places = PlaceNameCache.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if row.item.isVideo {
                        AssetVideoPlayer(localIdentifier: row.item.localIdentifier)
                    } else {
                        TimeOffsetLargeImage(localIdentifier: row.item.localIdentifier)
                    }

                    infoCard
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(row.item.isVideo
                             ? String(localized: "视频预览")
                             : String(localized: "照片预览"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .task(id: row.id) {
                if let latitude = row.match.latitude,
                   let longitude = row.match.longitude {
                    places.request(latitude: latitude, longitude: longitude)
                }
            }
        }
    }

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            infoRow(String(localized: "拍摄时间"),
                    row.date.formatted(.dateTime.year().month().day().hour().minute()))

            if offsetMinutes != 0 {
                infoRow(String(localized: "匹配时间"),
                        TimeOffset.shifted(row.date, by: offsetMinutes)
                            .formatted(.dateTime.year().month().day().hour().minute()))
            }

            Divider()

            HStack(spacing: 8) {
                Circle()
                    .fill(color)
                    .frame(width: 9, height: 9)
                Text(row.match.confidence.label)
                    .font(.headline)
                Spacer()
                if let radius = row.match.radiusText {
                    Text(radius)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if let latitude = row.match.latitude,
               let longitude = row.match.longitude {
                infoRow(String(localized: "地点"),
                        places.name(latitude: latitude, longitude: longitude)
                            ?? String(localized: "查地名…"))
                infoRow(String(localized: "坐标"),
                        String(format: "%.5f, %.5f", latitude, longitude))
                infoRow(String(localized: "依据"), row.match.note)
            } else {
                Text(row.match.note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(width: 88, alignment: .leading)
            Text(value)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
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

// MARK: - 大图

private struct TimeOffsetLargeImage: View {

    let localIdentifier: String

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 460)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(.secondarySystemBackground))
                    ProgressView()
                }
                .frame(maxWidth: .infinity, minHeight: 240, maxHeight: 460)
            }
        }
        .task(id: localIdentifier) {
            image = await TimeOffsetPhotoLoader.load(id: localIdentifier)
        }
    }
}

private enum TimeOffsetPhotoLoader {

    private final class Box: @unchecked Sendable {
        var done = false
    }

    static func load(id: String) async -> UIImage? {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
        guard let asset = assets.firstObject else { return nil }

        return await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true

            let box = Box()
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 1600, height: 1600),
                contentMode: .aspectFit,
                options: options
            ) { image, info in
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
