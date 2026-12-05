import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var permissions: PermissionStore
    @EnvironmentObject private var scanner: ScanService

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    headlineCard
                    statsRow
                    scanButton
                    locationCard
                    footer
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("补位")
            .navigationBarTitleDisplayMode(.large)
        }
        .task {
            if scanner.summary == nil {
                await scanner.scan()
            }
        }
    }

    // MARK: - 主卡片

    private var headlineCard: some View {
        VStack(spacing: 10) {
            if let summary = scanner.summary {
                Text("\(summary.missingTotal)")
                    .font(.system(size: 64, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .contentTransition(.numericText())

                Text("个文件缺位置")
                    .font(.headline)
                    .foregroundStyle(.secondary)

                if summary.missingRecent30Days > 0 {
                    Text("其中最近 30 天 \(summary.missingRecent30Days) 个")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if scanner.isScanning {
                ProgressView()
                    .scaleEffect(1.2)
                    .padding(.vertical, 30)
                Text("正在扫描相册…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text("—")
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .foregroundStyle(.tertiary)
                Text("还没扫描")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
    }

    // MARK: - 分类统计

    private var statsRow: some View {
        HStack(spacing: 12) {
            statCard(
                title: "照片",
                missing: scanner.summary?.missingPhotos,
                total: scanner.summary?.totalPhotos,
                icon: "photo"
            )
            statCard(
                title: "视频",
                missing: scanner.summary?.missingVideos,
                total: scanner.summary?.totalVideos,
                icon: "video"
            )
        }
    }

    private func statCard(title: String, missing: Int?, total: Int?, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.footnote)
                .foregroundStyle(.secondary)

            Text(missing.map(String.init) ?? "—")
                .font(.system(size: 30, weight: .semibold, design: .rounded))

            Text(total.map { "共 \($0) 个" } ?? " ")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - 扫描按钮

    private var scanButton: some View {
        Button {
            Task { await scanner.scan() }
        } label: {
            HStack(spacing: 8) {
                if scanner.isScanning {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
                Text(scanner.isScanning ? "扫描中…" : "重新扫描")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(scanner.isScanning)
    }

    // MARK: - 定位状态

    private var locationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: permissions.locationOK ? "location.fill" : "location.slash")
                    .foregroundStyle(permissions.locationOK ? Color.green : Color.orange)
                Text("定位采集")
                    .font(.headline)
                Spacer()
                Text(permissions.locationStatusText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Text(permissions.hasAlwaysLocation
                 ? "已拿到「始终允许」。轨迹采集器将在第 2 步接入。"
                 : "还需要「始终允许」，否则 App 关闭后记不到位置。")
                .font(.footnote)
                .foregroundStyle(.secondary)

            if !permissions.hasAlwaysLocation {
                Button("去设置里改成「始终允许」") {
                    permissions.openSettings()
                }
                .font(.footnote)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - 页脚

    private var footer: some View {
        VStack(spacing: 4) {
            if let date = scanner.summary?.scannedAt {
                Text("上次扫描：\(date.formatted(date: .omitted, time: .shortened))")
            }
            Text("M1 第 1 步 · 只统计，不写入")
        }
        .font(.caption2)
        .foregroundStyle(.tertiary)
        .padding(.top, 8)
    }
}
