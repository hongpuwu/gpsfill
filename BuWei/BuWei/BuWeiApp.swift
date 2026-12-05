import SwiftUI
import SwiftData

@main
struct BuWeiApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(for: [Anchor.self, MediaRecord.self, TagOperation.self])
    }
}

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var permissions = PermissionStore()
    @StateObject private var scanner = ScanService()

    var body: some View {
        Group {
            if permissions.isReady {
                HomeView()
                    .environmentObject(permissions)
                    .environmentObject(scanner)
                    .transition(.opacity)
            } else {
                OnboardingView()
                    .environmentObject(permissions)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: permissions.isReady)
        .task {
            await permissions.refresh()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await permissions.refresh() }
            }
        }
    }
}
