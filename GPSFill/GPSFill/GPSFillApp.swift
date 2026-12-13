import SwiftUI
import SwiftData
import UIKit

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
            if permissions.isReady, let screen = AppDebug.pendingScreen {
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
                    .environmentObject(recorder)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: permissions.isReady)
        .task(id: permissions.isReady) {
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

    static var pendingScreen: String? {
        #if DEBUG
        ProcessInfo.processInfo.environment["GPSFILL_SHOW"]
        #else
        nil
        #endif
    }
}

extension RootView {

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
