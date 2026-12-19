import SwiftUI
import Photos
import SwiftData

struct SettingsView: View {

    @EnvironmentObject private var permissions: PermissionStore
    @EnvironmentObject private var library: MediaLibrary
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var recorder = TrackRecorder.shared
    @ObservedObject private var pro = ProStore.shared

    @State private var skipScreenshots = true
    @State private var showTrackLog = false
    @State private var showClearConfirm = false
    @State private var showPrivacy = false
    @State private var showMailAlert = false
    @State private var showPaywall = false
    @State private var showTimeOffset = false

    var body: some View {
        NavigationStack {
            Form {
                // MARK: 权限
                Section {
                    permissionRow(
                        icon: "photo.on.rectangle",
                        title: String(localized: "照片库"),
                        value: permissions.photoStatusText,
                        ok: permissions.photosFull,
                        warning: permissions.photosFull ? nil : String(localized: "只能处理「完全访问」下的文件"),
                        action: { Task { await permissions.requestPhotosAccess() } }
                    )

                    permissionRow(
                        icon: "location.fill",
                        title: String(localized: "定位"),
                        value: permissions.locationStatusText,
                        ok: permissions.hasAlwaysLocation,
                        warning: locationWarning,
                        action: { Task { await permissions.requestLocationAccess() } }
                    )

                    if permissions.locationOK, !permissions.hasPreciseAccuracy {
                        permissionRow(
                            icon: "scope",
                            title: String(localized: "定位精度"),
                            value: String(localized: "大致位置"),
                            ok: false,
                            warning: String(localized: "补出来的地点会偏得比较多"),
                            action: { permissions.requestTemporaryPreciseAccuracy() }
                        )
                    }
                } header: {
                    Text("权限")
                }

                // MARK: 采集
                Section {
                    Picker("采集模式", selection: $recorder.mode) {
                        ForEach(TrackMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    Text(recorder.mode.detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    HStack {
                        Text("今天的点")
                        Spacer()
                        Text("\(recorder.todayCount)")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("累计")
                        Spacer()
                        Text("\(recorder.anchorCount)")
                            .foregroundStyle(.secondary)
                    }

                    Button("看轨迹明细") { showTrackLog = true }
                        .disabled(recorder.anchorCount == 0)
                } header: {
                    Text("轨迹采集")
                } footer: {
                    Text(trackFooterText)
                }

                // MARK: 购买
                Section {
                    HStack {
                        Text("完整版")
                        Spacer()
                        Text(pro.isPro ? String(localized: "已解锁") : String(localized: "免费版"))
                            .foregroundStyle(pro.isPro ? Color.green : Color.secondary)
                    }

                    if !pro.isPro {
                        HStack {
                            Text("免费额度")
                            Spacer()
                            Text("\(pro.freeUsed)/\(pro.freeLimit)")
                                .foregroundStyle(.secondary)
                        }

                        Button("解锁完整版") { showPaywall = true }

                        Button("恢复购买") {
                            Task { await pro.restore() }
                        }
                    }
                } header: {
                    Text("购买")
                } footer: {
                    Text("免费版最多补 100 张照片和视频；一次买断后不限数量，换手机可用同一个 Apple ID 恢复。")
                }

                // MARK: 扫描
                Section {
                    Picker("默认范围", selection: $library.range) {
                        ForEach(ScanRange.allCases) { range in
                            Text(range.longLabel).tag(range)
                        }
                    }

                    Toggle("跳过截图和录屏", isOn: $skipScreenshots)
                        .onChange(of: skipScreenshots) { _, value in
                            UserDefaults.standard.set(value, forKey: "skipScreenshots")
                            Task { await library.refresh(force: true) }
                        }

                    Button {
                        showTimeOffset = true
                    } label: {
                        HStack {
                            Text("时间校准")
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(TimeOffset.text(library.timeOffsetMinutes))
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(!library.isScanned)
                } header: {
                    Text("扫描")
                } footer: {
                    Text("关掉这个开关，截图和录屏也会被算进「缺位置」里。给截图补位置通常没什么意义，所以默认跳过。")
                }

                // MARK: 数据
                Section {
                    Button("清空轨迹数据", role: .destructive) {
                        showClearConfirm = true
                    }
                    .disabled(recorder.anchorCount == 0)
                } header: {
                    Text("数据")
                } footer: {
                    Text("清空只影响轨迹点，已经补进相册的位置不受影响。所有数据都只存在这台手机上，不会上传。")
                }

                // MARK: 关于
                Section {
                    Button("隐私政策") { showPrivacy = true }

                    Button("反馈") { openFeedback() }

                    HStack {
                        Text("存储")
                        Spacer()
                        Text(storageText)
                            .foregroundStyle(storageOK ? Color.secondary : Color.red)
                    }

                    HStack {
                        Text("版本")
                        Spacer()
                        Text(Self.versionText)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("名称")
                        Spacer()
                        Text("万能GPS补全")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("轨迹保留")
                        Spacer()
                        Text("90 天后降采样")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("关于")
                }

                #if DEBUG
                Section {
                    Button("重置免费额度（调试）") {
                        pro.debugResetFreeQuota()
                    }
                    .foregroundStyle(.red)
                } header: {
                    Text("调试")
                } footer: {
                    Text("清掉本机两处免费计数（UserDefaults + Keychain），只在 Debug 包里出现。")
                }
                #endif
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                skipScreenshots = UserDefaults.standard.object(forKey: "skipScreenshots") as? Bool ?? true
                Task { await permissions.refresh() }
            }
            .sheet(isPresented: $showPrivacy) {
                PrivacyPolicyView()
            }
            .sheet(isPresented: $showPaywall) {
                PaywallView()
            }
            .sheet(isPresented: $showTimeOffset) {
                TimeOffsetView(day: library.latestMissingDay ?? Date(),
                               minutes: library.timeOffsetMinutes)
                    .environmentObject(library)
            }
            .alert("没找到可用的邮件 App", isPresented: $showMailAlert) {
                Button("复制邮箱地址") { FeedbackMail.copyAddress() }
                Button("好", role: .cancel) {}
            } message: {
                Text("可以手动发到 \(FeedbackMail.address)。在「设置 → 邮件」里添加账户后，这个按钮会直接打开写好的草稿。")
            }
            .sheet(isPresented: $showTrackLog) {
                TrackLogView()
                    .environmentObject(PlaceNameCache.shared)
            }
            .confirmationDialog("清空全部轨迹？", isPresented: $showClearConfirm, titleVisibility: .visible) {
                Button("清空", role: .destructive) {
                    clearAnchors()
                }
            } message: {
                Text("清空后不能再用轨迹补新的位置，已经补进相册的不受影响。")
            }
        }
    }

    // MARK: - 小工具

    /// 说明要跟着当前模式变，不然切到省电/高精度还写着「标准模式」
    private var trackFooterText: String {
        switch recorder.mode {
        case .saver:
            return String(localized: "只在系统因为显著位置变化叫醒 App 时记一个点，不开 GPS，几乎不耗电。代价是两点之间可能隔几百米，按轨迹补出来的位置会粗一些。")
        case .standard:
            return String(localized: "系统会在你移动约 500 米、或进出常去地点时叫醒 App 记一个点。每次最多补 6 秒高精度定位，精度到 60 米立刻停，一天下来 GPS 总时长通常在 4 分钟以内。")
        case .precise:
            return String(localized: "持续记录轨迹，状态栏会一直显示定位箭头。适合需要更精确位置的时候短暂使用，用完切回「标准」即可。")
        }
    }

    private var locationWarning: String? {
        if permissions.hasAlwaysLocation { return nil }
        switch permissions.locationStatus {
        case .authorizedWhenInUse:
            return String(localized: "改成「始终允许」后，随时都能匹配到位置，几乎不耗电")
        case .restricted:
            return String(localized: "系统限制了定位")
        default:
            return String(localized: "开启后台轨迹后，随时都能匹配到位置，几乎不耗电")
        }
    }

    private func permissionRow(icon: String,
                               title: String,
                               value: String,
                               ok: Bool,
                               warning: String?,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(ok ? Color.green : Color.orange)
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(title)
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(value)
                            .font(.footnote)
                            .foregroundStyle(ok ? Color.secondary : Color.orange)
                    }
                    if let warning {
                        Text(warning)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func openFeedback() {
        let context = [
            String(localized: "照片权限"): permissions.photoStatusText,
            String(localized: "定位权限"): permissions.locationStatusText,
            String(localized: "已采集轨迹点"): "\(recorder.anchorCount)",
        ]
        FeedbackMail.open(context: context) { showMailAlert = true }
    }

    private func clearAnchors() {
        let context = Persistence.shared.mainContext
        let all = (try? context.fetch(FetchDescriptor<Anchor>())) ?? []
        for anchor in all {
            context.delete(anchor)
        }
        try? context.save()
        recorder.refreshStats()
    }

    private var storageOK: Bool { Persistence.shared.state == .normal }

    private var storageText: String {
        switch Persistence.shared.state {
        case .normal: return String(localized: "本机数据库正常")
        case .memoryOnly: return String(localized: "临时模式，不会保存")
        case .rebuilt: return String(localized: "已重建，旧文件已备份")
        }
    }

    private static var versionText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }
}
