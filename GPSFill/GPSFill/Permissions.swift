import Foundation
import Photos
import PhotosUI
import CoreLocation
import UIKit

/// 统一管理照片库和定位的授权状态
@MainActor
final class PermissionStore: ObservableObject {

    @Published private(set) var photoStatus: PHAuthorizationStatus = .notDetermined
    @Published private(set) var locationStatus: CLAuthorizationStatus = .notDetermined
    @Published private(set) var accuracyAuthorization: CLAccuracyAuthorization = .reducedAccuracy
    @Published private(set) var isRequesting = false

    private let locationManager = CLLocationManager()
    private var pollTask: Task<Void, Never>?

    init() {
        // 用户可能在系统设置里改过，进页面先读真实状态
        locationStatus = locationManager.authorizationStatus
        accuracyAuthorization = locationManager.accuracyAuthorization
    }

    var photosOK: Bool {
        photoStatus == .authorized || photoStatus == .limited
    }

    var photosFull: Bool {
        photoStatus == .authorized
    }

    var locationOK: Bool {
        locationStatus == .authorizedAlways || locationStatus == .authorizedWhenInUse
    }

    /// 定位是否拿到「始终允许」——后台采集的前提
    var hasAlwaysLocation: Bool {
        locationStatus == .authorizedAlways
    }

    var hasPreciseAccuracy: Bool {
        accuracyAuthorization == .fullAccuracy
    }

    var isReady: Bool { photosOK && locationOK }

    var photoStatusText: String {
        switch photoStatus {
        case .notDetermined: return "未授权"
        case .restricted: return "受系统限制"
        case .denied: return "已拒绝"
        case .authorized: return "完全访问"
        case .limited: return "有限访问"
        @unknown default: return "未知"
        }
    }

    var locationStatusText: String {
        switch locationStatus {
        case .notDetermined: return "未授权"
        case .restricted: return "受系统限制"
        case .denied: return "已拒绝"
        case .authorizedAlways: return "始终允许"
        case .authorizedWhenInUse: return "仅使用期间"
        @unknown default: return "未知"
        }
    }

    func refresh() async {
        photoStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        locationStatus = locationManager.authorizationStatus
        accuracyAuthorization = locationManager.accuracyAuthorization
    }

    func requestPhotos() async {
        isRequesting = true
        defer { isRequesting = false }

        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        photoStatus = status
    }

    /// 请求定位。要「始终允许」才有后台轨迹。
    func requestLocation() async {
        isRequesting = true
        defer { isRequesting = false }

        if locationManager.authorizationStatus == .notDetermined {
            // 直接要 Always，系统会先弹 When In Use，再在后台时机升级
            locationManager.requestAlwaysAuthorization()
            await waitForLocationDecision()
        }

        // 已经是「使用期间」的，再要一次会走系统升级弹窗（部分机型直接进设置）
        if locationManager.authorizationStatus == .authorizedWhenInUse {
            locationManager.requestAlwaysAuthorization()
            await waitForLocationDecision(timeout: 6)
        }

        locationStatus = locationManager.authorizationStatus
        accuracyAuthorization = locationManager.accuracyAuthorization
    }

    private func waitForLocationDecision(timeout: Int = 24) async {
        pollTask?.cancel()
        for _ in 0..<timeout {
            try? await Task.sleep(nanoseconds: 500_000_000)
            let status = locationManager.authorizationStatus
            if status != .notDetermined {
                locationStatus = status
                accuracyAuthorization = locationManager.accuracyAuthorization
                return
            }
        }
    }

    /// 临时申请一次精确位置（用户选了「大致位置」时）
    func requestTemporaryPreciseAccuracy() {
        guard accuracyAuthorization == .reducedAccuracy else { return }
        locationManager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "PreciseFix") { _ in }
    }

    func presentLimitedPicker() {
        guard let top = UIApplication.shared.topViewController else { return }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top)
    }

    func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

// MARK: - 取当前最上层 VC（给有限相册选择器用）

extension UIApplication {
    var topViewController: UIViewController? {
        let scene = connectedScenes.first { $0.activationState == .foregroundActive } as? UIWindowScene
        var controller = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let presented = controller?.presentedViewController {
            controller = presented
        }
        return controller
    }
}
