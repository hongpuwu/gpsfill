import SwiftUI
import SwiftData
import UIKit
import Photos

@main
struct GPSFillApp: App {

    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(Persistence.shared.container)
    }
}

/// 后台唤醒（显著位置变化 / 停留点）时 App 会被系统直接拉起，
/// 这种情况下 SwiftUI 的视图不一定会出现，所以采集器必须在
/// didFinishLaunching 里就准备好。
final class AppDelegate: NSObject, UIApplicationDelegate {

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        MainActor.assumeIsolated {
            TrackRecorder.shared.prepare(container: Persistence.shared.container)
        }
        return true
    }
}

struct RootView: View {

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext

    @StateObject private var permissions = PermissionStore()
    @StateObject private var library = MediaLibrary()
    @StateObject private var places = PlaceNameCache.shared
    @StateObject private var writer = LocationWriter()
    @ObservedObject private var recorder = TrackRecorder.shared

    var body: some View {
        Group {
            if AppDebug.forceOnboarding {
                OnboardingView()
                    .environmentObject(permissions)
            } else if permissions.isReady, let screen = AppDebug.pendingScreen {
                debugScreen(screen)
                    .environmentObject(permissions)
                    .environmentObject(library)
                    .environmentObject(places)
                    .environmentObject(writer)
            } else if permissions.isReady {
                HomeView()
                    .environmentObject(permissions)
                    .environmentObject(library)
                    .environmentObject(places)
                    .environmentObject(writer)
                    .transition(.opacity)
            } else {
                OnboardingView()
                    .environmentObject(permissions)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: permissions.isReady)
        .task(id: permissions.isReady) {
            ProStore.shared.start()
            await permissions.refresh()
            recorder.refreshStats()

            // 授权到手就把相册扫一遍，不依赖具体哪个页面出现
            if permissions.isReady, !library.isScanned {
                await library.refresh()
            }
        }
        // 自检单独放一个 task：上面那个的 id 是 isReady，会先 false 后 true 跑两遍，
        // 第一遍在写库中途被取消，会让 isWorking 卡住，自检就再也跑不成了
        .task {
            #if DEBUG
            await permissions.refresh()
            let logURL = URL.documentsDirectory.appending(path: "selftest.txt")
            switch ProcessInfo.processInfo.environment["GPSFILL_SELFTEST"] {
            case "1":
                await writer.debugSelfTest(writeTo: logURL)
            case "seed":
                print("seeded \(await writer.debugSeed(count: 3))")
            case "undoitem":
                await writer.debugSelfTestSingleItem(writeTo: logURL)
            case "writetest":
                // 等启动时那次扫描跑完，否则 refresh 会被 isWorking 直接挡掉
                var waited = 0
                while library.isWorking, waited < 40 {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    waited += 1
                }
                if !library.isScanned || library.locatable.isEmpty {
                    await library.refresh(force: true)
                }
                let before = library.locatable.count
                let targets = library.locatable.prefix(2).map {
                    LocationWriter.Target(localIdentifier: $0.id,
                                          latitude: 30.25901,
                                          longitude: 120.13011)
                }
                var lines = ["start \(Date())", "locatable before=\(before)"]
                if let batch = await writer.apply(targets, source: .manualPlace) {
                    library.handleWritten(ids: batch.itemIDs)
                    lines.append("after write=\(library.locatable.count) batch=\(batch.itemIDs.count)")
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    let undone = await writer.undo(batchID: batch.id)
                    await library.handleUndone(ids: batch.itemIDs)
                    lines.append("undone=\(undone) after undo=\(library.locatable.count)")
                } else {
                    lines.append("apply failed: \(writer.lastError ?? "nil")")
                }
                try? lines.joined(separator: "\n").write(to: logURL, atomically: true, encoding: .utf8)
            default:
                break
            }
            #endif
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await permissions.refresh()
                    recorder.refreshStats()
                    recorder.fixOnLaunch()
                    // 回到前台重新扫一遍：刚拍/刚导入的文件要立刻出现
                    if permissions.isReady, library.isScanned {
                        await library.refresh()
                    }
                }
            }
        }
        .onChange(of: permissions.locationStatus) { _, status in
            if status == .authorizedAlways || status == .authorizedWhenInUse {
                recorder.startMonitoring()
            }
        }
    }
}

// MARK: - 调试直达

/// 真机上没法用命令行点屏幕。想核对某个页面的真实渲染，
/// 就用 DEVICECTL_CHILD_GPSFILL_SHOW=<名字> 启动，直接落到那一页。
/// Release 里 pendingScreen 恒为 nil，这段代码会被优化掉。
enum AppDebug {

    static var forceOnboarding: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["GPSFILL_DEBUG_ONBOARDING"] == "1"
        #else
        false
        #endif
    }

    static var pendingScreen: String? {
        #if DEBUG
        ProcessInfo.processInfo.environment["GPSFILL_SHOW"]
        #else
        nil
        #endif
    }
}

extension RootView {

    static var debugDetailRow: MediaRow? {
        let assets = PHAsset.fetchAssets(with: .video, options: nil)
        guard let asset = assets.firstObject, let date = asset.creationDate else { return nil }
        let item = MediaItem(localIdentifier: asset.localIdentifier,
                             creationDate: date,
                             isVideo: true,
                             duration: asset.duration)
        return MediaRow(item: item, match: .none)
    }

    @ViewBuilder
    func debugScreen(_ name: String) -> some View {
        NavigationStack {
            switch name {
            case "waiting":
                SelectView(mode: .unmatched)
            case "history":
                HistoryView()
            case "place":
                PlacePickerView(initialCenter: nil, count: 12) { _ in }
            case "batch":
                if let batch = writer.batches().first {
                    BatchDetailView(batch: batch) {}
                } else {
                    ProgressView("还没有补全记录…")
                }
            case "settings":
                SettingsView()
            case "detail":
                if let row = Self.debugDetailRow {
                    MediaDetailView(row: row)
                } else {
                    ProgressView("相册里没有视频")
                }
            case "paywall":
                PaywallView()
            case "timeoffset":
                TimeOffsetDebugLauncher()
            case "privacy":
                PrivacyPolicyView()
            case "tracklog":
                Color.clear
                    .sheet(isPresented: .constant(true)) { TrackLogView() }
            case "daterange":
                // 等扫描完再建，否则候选是空的
                if library.allUnmatched.isEmpty {
                    ProgressView("扫描中…")
                } else {
                    DateRangeSheet(initialRange: nil, dates: library.allUnmatched.map(\.date)) { _ in }
                }
            default:
                SelectView(mode: .locatable)
            }
        }
    }
}

/// 调试直达用：等第一次扫描完，再带着「最近一天缺位置的照片」打开校准页
private struct TimeOffsetDebugLauncher: View {

    @EnvironmentObject private var library: MediaLibrary

    var body: some View {
        if library.isScanned {
            TimeOffsetView(day: library.latestMissingDay ?? Date(),
                           minutes: library.timeOffsetMinutes)
        } else {
            ProgressView("正在扫相册…")
        }
    }
}
