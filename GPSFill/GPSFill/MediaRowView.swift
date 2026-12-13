import SwiftUI
import Photos
import AVKit
import UIKit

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
                    Text(placeText ?? (row.match.hasPosition
                                       ? String(localized: "查地名…")
                                       : String(localized: "无轨迹")))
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
