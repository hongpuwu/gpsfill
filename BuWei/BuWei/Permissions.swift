import Foundation
import Photos
import CoreLocation
import UIKit

/// 统一管理照片库和定位的授权状态
@MainActor
final class PermissionStore: ObservableObject {

    @Published private(set) var photoStatus: PHAuthorizationStatus = .notDetermined
    @Published private(set) var locationStatus: CLAuthorizationStatus = .notDetermined
    @Published private(set) var isRequesting = false

    private let locationManager = CLLocationManager()

    var photosOK: Bool {
        photoStatus == .authorized || photoStatus == .limited
    }

    var locationOK: Bool {
        locationStatus == .authorizedAlways || locationStatus == .authorizedWhenInUse
    }

    /// 定位是否拿到「始终允许」——后台采集的前提
    var hasAlwaysLocation: Bool {
        locationStatus == .authorizedAlways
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
        case .authorizedWhenInUse: return "使用期间"
        @unknown default: return "未知"
        }
    }

    func refresh() async {
        photoStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        locationStatus = locationManager.authorizationStatus
    }

    func requestPhotos() async {
        isRequesting = true
        defer { isRequesting = false }

        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        photoStatus = status

        if status == .limited {
            // 引导用户去设置里改成完全访问
            PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: UIApplication.shared.topViewController ?? UIViewController())
        }
    }

    func requestLocation() async {
        isRequesting = true
        defer { isRequesting = false }

        if locationManager.authorizationStatus == .notDetermined {
            locationManager.requestAlwaysAuthorization()
            // 授权弹窗由系统处理，轮询等待用户选择
            for _ in 0..<24 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                let status = locationManager.authorizationStatus
                if status != .notDetermined {
                    locationStatus = status
                    return
                }
            }
        }

        locationStatus = locationManager.authorizationStatus
    }

    func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

// MARK: - 取当前最上层 VC（给有限相册选择器用）

private extension UIApplication {
    var topViewController: UIViewController? {
        let scene = connectedScenes.first { $0.activationState == .foregroundActive } as? UIWindowScene
        var controller = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let presented = controller?.presentedViewController {
            controller = presented
        }
        return controller
    }
}
