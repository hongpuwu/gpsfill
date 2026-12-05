import SwiftUI
import Photos
import UIKit

struct ContentView: View {
    @StateObject private var engine = ProbeEngine()

    var body: some View {
        NavigationStack {
            ZStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        intro
                        permissionsSection
                        scanSection
                        writeSection
                        inspectSection
                        logSection
                    }
                    .padding(16)
                }

                if engine.isBusy {
                    Color.black.opacity(0.15).ignoresSafeArea()
                    ProgressView("处理中…")
                        .padding(22)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .navigationTitle("M0 定位验证")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                if CommandLine.arguments.contains("-autoprobe") {
                    await engine.autoProbe()
                }
                if CommandLine.arguments.contains("-fileprobe") {
                    await engine.runFileLayerProbe()
                }
                if CommandLine.arguments.contains("-checklatest") {
                    await engine.reportLatest()
                }
                if CommandLine.arguments.contains("-exportprobe") || CommandLine.arguments.contains("exportprobe") {
                    await engine.runExportProbe()
                }
            }
        }
    }

    // MARK: - 说明

    private var intro: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("这次只验证三件事")
                .font(.headline)
            Text("""
            1. 能不能给相册里「已存在」的照片和视频写入位置
            2. 写入后，相册里能不能看到（数据库层）
            3. 把文件导出后，位置还在不在（文件层）← 最关键
            """)
            .font(.footnote)
            .foregroundStyle(.secondary)

            Text("按 1 → 2 → 3 → 4 的顺序点。按钮上的数字就是顺序。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - 1. 权限

    private var permissionsSection: some View {
        section("① 授权") {
            VStack(spacing: 10) {
                Button {
                    Task { await engine.requestPhotoAccess() }
                } label: {
                    label("申请照片权限（需要「完全访问」）", icon: "photo.on.rectangle.angled")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    Task { await engine.requestLocationAccess() }
                } label: {
                    label("申请定位权限", icon: "location.fill")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: - 2. 扫描

    private var scanSection: some View {
        section("② 扫描缺位置的媒体") {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    Task { await engine.scan() }
                } label: {
                    label("开始扫描相册", icon: "magnifyingglass")
                }
                .buttonStyle(.borderedProminent)

                if !engine.photos.isEmpty {
                    Text("照片 \(engine.photos.count) 个缺位置，点一个选中：")
                        .font(.footnote).foregroundStyle(.secondary)
                    thumbStrip(engine.photos, selection: $engine.selectedPhotoID, isVideo: false)
                }

                if !engine.videos.isEmpty {
                    Text("视频 \(engine.videos.count) 个缺位置，点一个选中：")
                        .font(.footnote).foregroundStyle(.secondary)
                    thumbStrip(engine.videos, selection: $engine.selectedVideoID, isVideo: true)
                }
            }
        }
    }

    // MARK: - 3. 写入

    private var writeSection: some View {
        section("③ 写入位置（数据库层）") {
            VStack(spacing: 10) {
                Button {
                    Task { await engine.tagSelectedPhoto() }
                } label: {
                    label("给选中的照片写入当前位置", icon: "mappin.and.ellipse")
                }
                .buttonStyle(.borderedProminent)
                .disabled(engine.selectedPhoto == nil)

                Button {
                    Task { await engine.tagSelectedVideo() }
                } label: {
                    label("给选中的视频写入当前位置", icon: "video.badge.checkmark")
                }
                .buttonStyle(.borderedProminent)
                .disabled(engine.selectedVideo == nil)

                Text("写完去「照片」App 打开这张照片/视频，上滑看地图有没有出现。")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - 4. 导出检查

    private var inspectSection: some View {
        section("④ 导出原文件，查文件里的 GPS") {
            VStack(spacing: 10) {
                Button {
                    Task { await engine.inspectSelectedPhoto() }
                } label: {
                    label("导出并检查选中的照片", icon: "doc.text.magnifyingglass")
                }
                .buttonStyle(.bordered)
                .disabled(engine.selectedPhoto == nil)

                Button {
                    Task { await engine.inspectSelectedVideo() }
                } label: {
                    label("导出并检查选中的视频", icon: "film.stack")
                }
                .buttonStyle(.bordered)
                .disabled(engine.selectedVideo == nil)

                if let url = engine.exportedURL {
                    ShareLink(item: url) {
                        label("分享导出文件（AirDrop 到 Mac 再查一次）", icon: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)

                    Text("已导出：\(url.lastPathComponent)")
                        .font(.caption2).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    // MARK: - 日志

    private var logSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("日志").font(.headline)
                Spacer()
                Button("复制") {
                    UIPasteboard.general.string = engine.copyLog()
                }
                .font(.footnote)
                Button("清空") { engine.clearLog() }
                    .font(.footnote)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(engine.logs) { line in
                        Text("\(line.timeText)  \(line.text)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(color(for: line.kind))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
                .padding(10)
            }
            .frame(height: 280)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    // MARK: - 复用组件

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func label(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .frame(maxWidth: .infinity)
    }

    private func thumbStrip(_ assets: [PHAsset], selection: Binding<String?>, isVideo: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(assets, id: \.localIdentifier) { asset in
                    AssetThumb(
                        asset: asset,
                        selected: selection.wrappedValue == asset.localIdentifier,
                        isVideo: isVideo
                    )
                    .onTapGesture { selection.wrappedValue = asset.localIdentifier }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func color(for kind: LogKind) -> Color {
        switch kind {
        case .info: return .primary
        case .ok: return .green
        case .fail: return .red
        case .warn: return .orange
        }
    }
}

// MARK: - 缩略图

struct AssetThumb: View {
    let asset: PHAsset
    let selected: Bool
    let isVideo: Bool

    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.15))
                        .overlay(ProgressView().scaleEffect(0.6))
                }
            }
            .frame(width: 88, height: 88)
            .clipped()

            if isVideo {
                Image(systemName: "play.fill")
                    .font(.system(size: 9))
                    .padding(5)
                    .background(.black.opacity(0.55), in: Circle())
                    .foregroundStyle(.white)
                    .padding(4)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 3)
        }
        .task(id: asset.localIdentifier) {
            image = await ThumbLoader.load(asset)
        }
    }
}

enum ThumbLoader {
    static func load(_ asset: PHAsset) async -> UIImage? {
        await withCheckedContinuation { cont in
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast

            var resumed = false
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 200, height: 200),
                contentMode: .aspectFill,
                options: options
            ) { image, _ in
                guard !resumed else { return }
                resumed = true
                cont.resume(returning: image)
            }
        }
    }
}
