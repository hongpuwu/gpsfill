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
            if permissions.isReady {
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

            #if DEBUG
            if ProcessInfo.processInfo.environment["GPSFILL_SELFTEST"] == "1" {
                await writer.debugSelfTest(
                    writeTo: URL.documentsDirectory.appending(path: "selftest.txt")
                )
            }
            #endif
            // 授权到手就把相册扫一遍，不依赖具体哪个页面出现
            if permissions.isReady, !library.isScanned {
                await library.refresh()
            }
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
