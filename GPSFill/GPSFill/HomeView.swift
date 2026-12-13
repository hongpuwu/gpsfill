import SwiftUI

struct HomeView: View {

    @EnvironmentObject private var permissions: PermissionStore
    @EnvironmentObject private var library: MediaLibrary
    @EnvironmentObject private var writer: LocationWriter
    @ObservedObject private var recorder = TrackRecorder.shared

    @State private var showTrackLog = false
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    rangePicker
                    limitedBanner
                    heroCard
                    secondaryCards
                    historyCard
                    trackCard
                    footer
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("万能GPS补全")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await library.refresh() }
                    } label: {
                        if library.isWorking {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(library.isWorking)
                }
            }
            .refreshable {
                await library.refresh()
            }
            .sheet(isPresented: $showTrackLog) {
                TrackLogView()
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
                    .environmentObject(permissions)
                    .environmentObject(library)
            }
        }
    }

    // MARK: - 扫描范围

    private var rangePicker: some View {
        Picker("范围", selection: $library.range) {
            ForEach(ScanRange.allCases) { range in
                Text(range.label).tag(range)
            }
        }
        .pickerStyle(.segmented)
    }

    // MARK: - 有限照片权限

    @ViewBuilder
    private var limitedBanner: some View {
        if permissions.photoStatus == .limited {
            Button {
                permissions.openSettings()
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("只授权了部分照片")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("现在只能看到你选中的那几张。改成「完全访问」，才能看到全部缺位置的文件。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Text("去设置")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                }
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 主卡片

    private var heroCard: some View {
        NavigationLink {
            SelectView(mode: .locatable)
        } label: {
            VStack(spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(library.isScanned ? "\(library.locatable.count)" : "—")
                        .font(.system(size: 68, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                    Text("个")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

                Text("\(library.range.longLabel)能补到位置的")
                    .font(.headline)
                    .foregroundStyle(.secondary)

                if library.isWorking {
                    ProgressView()
                        .padding(.top, 4)
                } else if library.isScanned {
                    HStack(spacing: 14) {
                        if library.matchInfo.high > 0 {
                            legend(color: .green, text: "很可能 \(library.matchInfo.high)")
                        }
                        if library.matchInfo.medium > 0 {
                            legend(color: .orange, text: "可能 \(library.matchInfo.medium)")
                        }
                        if library.matchInfo.total == 0 {
                            Text("这段时间还没有缺位置的文件")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 4)

                    if !library.locatable.isEmpty {
                        Text("点进去看补到哪")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                            .padding(.top, 2)
                    }
                } else {
                    Text("正在扫描相册…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .disabled(!library.isScanned)
    }

    private func legend(color: Color, text: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.footnote).foregroundStyle(.secondary)
        }
    }

    // MARK: - 无轨迹

    private var secondaryCards: some View {
        NavigationLink {
            SelectView(mode: .unmatched)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "clock.badge.questionmark")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)

                VStack(alignment: .leading, spacing: 3) {
                    Text("没轨迹的 \(library.unmatchedAllCount) 个")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("轨迹从装好 App 那天才开始记")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 6)

                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .disabled(!library.isScanned)
    }

    // MARK: - 补全记录

    @ViewBuilder
    private var historyCard: some View {
        let total = writer.totalTagged
        if total > 0 {
            NavigationLink {
                HistoryView()
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 26, height: 26)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("已补全 \(total) 个")
                            .font(.headline)
                        Text("补全记录 · 可整批撤销")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 6)

                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 4)
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 轨迹状态

    private var trackCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: permissions.hasAlwaysLocation ? "location.fill" : "location.slash")
                    .foregroundStyle(permissions.hasAlwaysLocation ? Color.green : Color.orange)
                Text("轨迹采集")
                    .font(.headline)
                Spacer()
                Text(permissions.locationStatusText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 0) {
                metric(value: "\(recorder.todayCount)", label: "今天的点")
                Divider().frame(height: 28)
                metric(value: "\(recorder.anchorCount)", label: "累计的点")
                Divider().frame(height: 28)
                metric(value: lastFixText, label: "最近一次")
            }

            Button {
                showTrackLog = true
            } label: {
                HStack {
                    Text("看轨迹明细")
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                }
                .font(.footnote)
            }
            .disabled(recorder.anchorCount == 0)

            Divider()

            Picker("采集模式", selection: $recorder.mode) {
                ForEach(TrackMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Text(recorder.mode.detail)
                .font(.caption)
                .foregroundStyle(.secondary)

            if !permissions.hasAlwaysLocation {
                Button("改成「始终允许」，否则关掉 App 就记不到") {
                    permissions.openSettings()
                }
                .font(.footnote)
            }

            if !permissions.hasPreciseAccuracy {
                Button("定位现在是「大致位置」，点这里临时开精确") {
                    permissions.requestTemporaryPreciseAccuracy()
                }
                .font(.footnote)
            }

            if recorder.isFixing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("正在补一次精确定位…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var lastFixText: String {
        guard let date = recorder.lastAnchorDate else { return "—" }
        let gap = Date().timeIntervalSince(date)
        if gap < 60 { return "刚刚" }
        if gap < 3600 { return "\(Int(gap / 60)) 分前" }
        if gap < 86400 { return "\(Int(gap / 3600)) 小时前" }
        return "\(Int(gap / 86400)) 天前"
    }

    private func metric(value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 20, weight: .semibold, design: .rounded))
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 页脚

    private var footer: some View {
        VStack(spacing: 4) {
            if let outcome = library.outcome {
                Text("扫了 \(outcome.totalScanned) 个，已有位置 \(outcome.alreadyLocated) 个跳过，无时间 \(outcome.noDate) 个")
            }
            Text("勾选后点「补全」，只写相册信息，不动文件")
        }
        .font(.caption2)
        .foregroundStyle(.tertiary)
        .multilineTextAlignment(.center)
        .padding(.top, 6)
    }
}
