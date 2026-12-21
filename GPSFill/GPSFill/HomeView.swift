import SwiftUI

struct HomeView: View {

    @EnvironmentObject private var permissions: PermissionStore
    @EnvironmentObject private var library: MediaLibrary
    @EnvironmentObject private var writer: LocationWriter
    @ObservedObject private var recorder = TrackRecorder.shared
    @ObservedObject private var pro = ProStore.shared

    @State private var showTrackLog = false
    @State private var showSettings = false
    @State private var showPreciseNote = false
    @State private var showPaywall = false
    @State private var showTimeOffset = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    banners
                    rangePicker
                    heroCard
                    historyCard
                    secondaryCards
                    trackCard
                    footer
                }
                .padding(16)
                .animation(.easeInOut(duration: 0.22), value: permissions.locationStatus)
                .animation(.easeInOut(duration: 0.22), value: permissions.accuracyAuthorization)
                .animation(.easeInOut(duration: 0.22), value: permissions.photoStatus)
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
                        showTimeOffset = true
                    } label: {
                        Image(systemName: "clock")
                            .foregroundStyle(library.timeOffsetMinutes == 0
                                             ? Color.primary
                                             : Color.accentColor)
                    }
                    .accessibilityLabel("时间校准")
                    .disabled(!library.isScanned)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await library.refresh(force: true) }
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
                await library.refresh(force: true)
            }
            .sheet(isPresented: $showTrackLog) {
                TrackLogView()
            }
            .sheet(isPresented: $showPaywall) {
                PaywallView()
            }
            .sheet(isPresented: $showTimeOffset) {
                TimeOffsetView(day: library.latestMissingDay ?? Date(),
                               minutes: library.timeOffsetMinutes)
                    .environmentObject(library)
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
                    .environmentObject(permissions)
                    .environmentObject(library)
            }
            // 首页是信息密度最高的卡片堆，字号放到 Accessibility 2 就够用，
            // 再大就会把图例和缩略图挤成几行
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
    }

    // MARK: - 权限提醒
    //
    // 必须的只有照片权限。后台轨迹是可选增强：没开也能靠相册里带定位的照片，
    // 或者手动指定地点，所以这里不再用红色警告催定位。

    @ViewBuilder
    private var banners: some View {
        storageBanner

        if pro.isQuotaExhausted {
            Button {
                showPaywall = true
            } label: {
                StorageBanner(icon: "lock.fill",
                              tint: .accentColor,
                              title: "免费额度已用完",
                              message: "已经补了 \(pro.freeUsed) 张。解锁完整版可以继续补任何数量的照片和视频。")
            }
            .buttonStyle(.plain)
        }

        if permissions.photoStatus == .limited {
            PermissionBanner(alert: .photosLimited) {
                handle(.photosLimited)
            }
        }

        if permissions.locationOK, !permissions.hasPreciseAccuracy {
            compactNotice(.locationImprecise)
        }

        if showsLocationOption {
            locationOptionNotice
        }
    }

    private var showsLocationOption: Bool {
        switch permissions.locationStatus {
        case .notDetermined, .denied, .authorizedWhenInUse:
            return true
        default:
            return false
        }
    }

    private var locationOptionTitle: String {
        switch permissions.locationStatus {
        case .authorizedWhenInUse:
            return String(localized: "后台轨迹只在前台记录")
        default:
            return String(localized: "后台轨迹未开启")
        }
    }

    private var locationOptionBenefit: String {
        switch permissions.locationStatus {
        case .authorizedWhenInUse:
            return String(localized: "改成「始终允许」后，随时都能匹配到位置，几乎不耗电")
        default:
            return String(localized: "开启后台轨迹后，随时都能匹配到位置，几乎不耗电")
        }
    }

    private var locationOptionActionTitle: String {
        permissions.locationStatus == .notDetermined
            ? String(localized: "开启")
            : String(localized: "去设置")
    }

    private var locationOptionNotice: some View {
        Button {
            Task { await permissions.requestLocationAccess() }
        } label: {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "location")
                    .font(.footnote)
                    .foregroundStyle(Color.accentColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(locationOptionTitle)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(locationOptionBenefit)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                Text(locationOptionActionTitle)
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Color.accentColor.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var storageBanner: some View {
        switch Persistence.shared.state {
        case .normal:
            EmptyView()

        case .memoryOnly:
            StorageBanner(icon: "externaldrive.badge.exclamationmark",
                          tint: .red,
                          title: String(localized: "这次记的轨迹存不下来"),
                          message: String(localized: "数据库打不开，App 退成了临时模式：能记能补，但重启之后轨迹就没了。已经补进相册的位置不受影响。"))

        case let .rebuilt(backupName):
            StorageBanner(icon: "externaldrive.badge.checkmark",
                          tint: .orange,
                          title: String(localized: "轨迹库已重建"),
                          message: String(localized: "旧数据库读不了，已经原样备份成 \(backupName)，新建的库是空的。之前补进相册的位置不受影响。"))
        }
    }

    private func compactNotice(_ alert: HomeAlert) -> some View {
        Button {
            handle(alert)
        } label: {
            compactNoticeLabel(icon: alert.icon,
                               tint: alert.tint,
                               title: alert.title,
                               actionTitle: String(localized: "去处理"))
        }
        .buttonStyle(.plain)
    }

    private func compactNoticeLabel(icon: String,
                                    tint: Color,
                                    title: String,
                                    actionTitle: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.footnote)
                .foregroundStyle(tint)
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 6)
            Text(actionTitle)
                .font(.caption)
                .foregroundStyle(tint)
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func handle(_ alert: HomeAlert) {
        switch alert {
        // 被拒过的权限系统不会再弹，只能去设置；精确位置可以当场申请
        case .photosLimited:
            permissions.openSettings()
        case .locationImprecise:
            permissions.requestTemporaryPreciseAccuracy()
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

    // MARK: - 主卡片
    //
    // 只放一个大数字没什么信息量：用户看不出来「这些能不能补上」「还差多少」。
    // 现在拆成三层——能补的个数、把握程度、这几张长什么样。

    private var scopeTitle: String {
        library.range == .all ? String(localized: "整个相册") : library.range.longLabel
    }

    private var heroCount: Int { library.locatable.count }
    private var rangeTotal: Int { library.matchInfo.total }
    private var rangeNone: Int { library.matchInfo.none }

    /// 「没匹配」入口要和首页范围一致
    private var heroUnmatchedRange: ClosedRange<Date>? {
        guard let start = library.range.startDate() else { return nil }
        return start...Date()
    }

    @ViewBuilder
    private var heroCard: some View {
        if !library.isScanned {
            heroPlaceholder
        } else if heroCount == 0 && rangeNone == 0 {
            heroAllClear
        } else if heroCount == 0 {
            NavigationLink {
                SelectView(mode: .unmatched, initialDateRange: heroUnmatchedRange)
            } label: {
                heroNoTrack
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink {
                SelectView(mode: .locatable)
            } label: {
                heroFilled
            }
            .buttonStyle(.plain)
        }
    }

    /// 有能自动补的
    private var heroFilled: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 5) {
                Text(scopeTitle)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                if rangeTotal > 0 {
                    Text("·")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                    Text("\(rangeTotal) 个文件缺位置")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(heroCount)")
                            .font(.system(size: 52, weight: .bold, design: .rounded))
                            .contentTransition(.numericText())
                        Text("个")
                            .font(.title3.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    Text("能自动补上")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                VStack(alignment: .leading, spacing: 5) {
                    if library.matchInfo.high > 0 {
                        legendRow(.green, String(localized: "很可能"), library.matchInfo.high)
                    }
                    if library.matchInfo.medium > 0 {
                        legendRow(.orange, String(localized: "可能"), library.matchInfo.medium)
                    }
                    if rangeNone > 0 {
                        legendRow(Color(.systemGray2), String(localized: "没匹配"), rangeNone)
                    }
                }
                .padding(.bottom, 6)
            }

            CoverageBar(high: library.matchInfo.high,
                        medium: library.matchInfo.medium,
                        none: rangeNone)

            if !library.locatable.isEmpty {
                thumbnails
            }

            HStack(spacing: 5) {
                Text("逐条确认要补哪")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.accentColor.opacity(0.7))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// 有几个缺位置的，但没有任何参考位置盖到
    private var heroNoTrack: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "clock.badge.questionmark")
                    .font(.title3)
                    .foregroundStyle(.orange)
                Text("\(scopeTitle)的 \(rangeNone) 个都没匹配上")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }

            Text("这些文件的拍摄时间附近没有可用位置。本机轨迹优先；没有轨迹结果时，再用带定位的照片作参考。也可以手动指定地点，或调整时间偏移。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 5) {
                Text("用「指定地点」按地点补")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.accentColor.opacity(0.7))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// 这段时间压根没有缺位置的
    private var heroAllClear: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 30))
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(scopeTitle)没有要补的")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text("这段时间拍的照片都带位置，或者还没拍新的。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var heroPlaceholder: some View {
        HStack(spacing: 12) {
            if library.isWorking {
                ProgressView()
            } else {
                Image(systemName: "photo.stack")
                    .foregroundStyle(.secondary)
            }
            Text(library.isWorking
                 ? String(localized: "正在扫相册…")
                 : String(localized: "还没扫描，下拉刷新试试"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var thumbnails: some View {
        ThumbnailStrip(items: library.locatable.prefix(12).map {
            ThumbnailStrip.Item(id: $0.id, isVideo: $0.item.isVideo)
        }, total: heroCount, size: 46)
    }

    private func legendRow(_ color: Color, _ label: String, _ value: Int) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("\(value)")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
        }
    }

    // MARK: - 没匹配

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
                    Text("没匹配的 \(library.unmatchedAllCount) 个")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("本机轨迹优先；没有轨迹结果时，用带定位的照片作参考，都没有的可以手动指定地点")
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
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!library.isScanned)
    }

    // MARK: - 补全记录

    @ViewBuilder
    private var historyCard: some View {
        let total = writer.totalTagged
        let latest = writer.latestBatchSummary()

        if total > 0 {
            NavigationLink {
                HistoryView()
            } label: {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.title3)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 26, height: 26)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("已补全 \(total) 个")
                                .font(.headline)
                Text(latest.map { String(localized: "最近一批 \($0.batch.count) 个 · \(batchTimeText($0.batch.createdAt))") }
                     ?? String(localized: "补全记录 · 可整批撤销"))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 6)

                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .padding(.top, 4)
                    }

                    if let latest, !latest.items.isEmpty {
                        ThumbnailStrip(items: latest.items.map {
                            ThumbnailStrip.Item(id: $0.localIdentifier, isVideo: $0.isVideo)
                        }, total: latest.batch.count, size: 40)
                    }
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private func batchTimeText(_ date: Date) -> String {
        let day = Calendar.current.isDateInToday(date)
            ? String(localized: "今天")
            : date.formatted(.dateTime.month().day())
        return "\(day) \(date.formatted(date: .omitted, time: .shortened))"
    }

    // MARK: - 轨迹状态

    private var trackCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: permissions.locationOK ? "location.fill" : "location")
                    .foregroundStyle(permissions.hasAlwaysLocation ? Color.green : Color.secondary)
                Text("轨迹采集")
                    .font(.headline)
                Spacer()
                Text(trackStatusText)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 0) {
                metric(value: "\(recorder.todayCount)", label: String(localized: "今天的点"))
                Divider().frame(height: 28)
                metric(value: "\(recorder.anchorCount)", label: String(localized: "累计的点"))
                Divider().frame(height: 28)
                metric(value: lastFixText, label: String(localized: "最近一次"))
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
            .onChange(of: recorder.mode) { _, mode in
                guard mode == .precise else {
                    withAnimation(.easeOut(duration: 0.2)) { showPreciseNote = false }
                    return
                }
                // 只轻轻提一句，不用弹窗打断，也不强调耗电
                withAnimation(.easeIn(duration: 0.2)) { showPreciseNote = true }
                Task {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    withAnimation(.easeOut(duration: 0.3)) { showPreciseNote = false }
                }
            }

            Text(recorder.mode.detail)
                .font(.caption)
                .foregroundStyle(.secondary)

            if showPreciseNote {
                HStack(spacing: 6) {
                    Image(systemName: "location.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.accentColor)
                    Text("高精度已开启，状态栏会显示定位箭头")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .transition(.opacity)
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
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var trackStatusText: String {
        switch permissions.locationStatus {
        case .notDetermined, .denied:
            return String(localized: "未开启")
        default:
            return permissions.locationStatusText
        }
    }

    private var lastFixText: String {
        guard let date = recorder.lastAnchorDate else { return "—" }
        let gap = Date().timeIntervalSince(date)
        if gap < 60 { return String(localized: "刚刚") }
        if gap < 3600 { return String(localized: "\(Int(gap / 60)) 分前") }
        if gap < 86400 { return String(localized: "\(Int(gap / 3600)) 小时前") }
        return String(localized: "\(Int(gap / 86400)) 天前")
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
            if library.timeOffsetMinutes != 0 {
                Button {
                    showTimeOffset = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "clock")
                        Text("时间校准")
                        Text(TimeOffset.text(library.timeOffsetMinutes))
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("时间校准"))
            }
            if let outcome = library.outcome {
                Text("扫了 \(outcome.totalScanned) 个，已有位置 \(outcome.referenceAnchors.count) 个当参考，无时间 \(outcome.noDate) 个")
            }
            Text("勾选后点「补全」，只写相册信息，不动文件")
        }
        .font(.caption2)
        .foregroundStyle(.tertiary)
        .multilineTextAlignment(.center)
        .padding(.top, 6)
    }
}

// MARK: - 首页提醒

enum HomeAlert: String, Identifiable {
    case locationImprecise
    case photosLimited

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .locationImprecise: return "location.viewfinder"
        case .photosLimited: return "photo.on.rectangle"
        }
    }

    var tint: Color {
        switch self {
        case .locationImprecise, .photosLimited: return .orange
        }
    }

    var title: String {
        switch self {
        case .locationImprecise: return String(localized: "定位只有「大致位置」")
        case .photosLimited: return String(localized: "只授权了部分照片")
        }
    }

    var message: String {
        switch self {
        case .locationImprecise:
            return String(localized: "精度只到公里级，补出来的位置可能差得挺远。打开「精确位置」才准。")
        case .photosLimited:
            return String(localized: "现在只看得到你选中的那几张，其他缺位置的文件根本不会出现。改成「完全访问」才能全部扫到。")
        }
    }

    var actionTitle: String {
        switch self {
        case .locationImprecise: return String(localized: "临时开启精确位置")
        case .photosLimited: return String(localized: "去设置改成完全访问")
        }
    }
}

private struct PermissionBanner: View {

    let alert: HomeAlert
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: alert.icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(alert.tint)
                    .frame(width: 30, height: 30)
                    .background(alert.tint.opacity(0.16), in: Circle())

                VStack(alignment: .leading, spacing: 4) {
                    Text(alert.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(alert.message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }

            Button(action: action) {
                Text(alert.actionTitle)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(alert.tint)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(alert.tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(alert.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(alert.tint.opacity(0.38), lineWidth: 1)
        }
    }
}

// MARK: - 存储告警

private struct StorageBanner: View {

    let icon: String
    let tint: Color
    let title: String
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(tint.opacity(0.16), in: Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(tint.opacity(0.38), lineWidth: 1)
        }
    }
}

// MARK: - 缩略图铺满一行

/// 按可用宽度尽量多放，放不下的收成「+N」。
/// 固定 4/5 个会在宽屏上留一片空白，所以改成按容器宽度算。
private struct ThumbnailStrip: View {

    struct Item: Identifiable {
        let id: String
        let isVideo: Bool
    }

    let items: [Item]
    /// 总共有多少个（可能比 items 多，多出来的显示 +N）
    let total: Int
    let size: CGFloat

    private let spacing: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            let capacity = max(1, Int((geo.size.width + spacing) / (size + spacing)))
            let shown = total > capacity ? capacity - 1 : min(items.count, capacity)

            HStack(spacing: spacing) {
                ForEach(items.prefix(shown)) { item in
                    AssetThumbnail(localIdentifier: item.id,
                                   isVideo: item.isVideo,
                                   size: size)
                }

                if total > shown {
                    Text("+\(total - shown)")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: size, height: size)
                        .background(Color(.tertiarySystemFill),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                Spacer(minLength: 0)
            }
        }
        .frame(height: size)
    }
}

// MARK: - 覆盖比例条

/// 高/中/无 三段按比例铺满，一眼看出这批缺位置的成色
private struct CoverageBar: View {

    let high: Int
    let medium: Int
    let none: Int

    var body: some View {
        GeometryReader { geo in
            let total = max(high + medium + none, 1)
            let width = geo.size.width

            HStack(spacing: 0) {
                if high > 0 {
                    Rectangle().fill(.green).frame(width: width * CGFloat(high) / CGFloat(total))
                }
                if medium > 0 {
                    Rectangle().fill(.orange).frame(width: width * CGFloat(medium) / CGFloat(total))
                }
                if none > 0 {
                    Rectangle().fill(Color(.systemGray3)).frame(width: width * CGFloat(none) / CGFloat(total))
                }
            }
        }
        .frame(height: 6)
        .background(Color(.tertiarySystemFill))
        .clipShape(Capsule())
    }
}
