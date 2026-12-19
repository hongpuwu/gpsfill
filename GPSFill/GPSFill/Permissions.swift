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
        // 用户可能在系统设置里改过，进页面先读真实状态。
        // 照片状态也要在 init 里读：否则首帧 isReady 是 false，
        // 已经授权过的用户会先闪一下引导页，首页权限提示也会晚一帧才对。
        photoStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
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

    /// 相册权限就够进门：后台轨迹是可选的，不开也能用带定位的照片当参考或手动指定地点
    var isReady: Bool { photosOK }

    var photoStatusText: String {
        switch photoStatus {
        case .notDetermined: return String(localized: "未授权")
        case .restricted: return String(localized: "受系统限制")
        case .denied: return String(localized: "已拒绝")
        case .authorized: return String(localized: "完全访问")
        case .limited: return String(localized: "有限访问")
        @unknown default: return String(localized: "未知")
        }
    }

    var locationStatusText: String {
        switch locationStatus {
        case .notDetermined: return String(localized: "未授权")
        case .restricted: return String(localized: "受系统限制")
        case .denied: return String(localized: "已拒绝")
        case .authorizedAlways: return String(localized: "始终允许")
        case .authorizedWhenInUse: return String(localized: "仅使用期间")
        @unknown default: return String(localized: "未知")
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

        let before = locationManager.authorizationStatus

        switch before {
        case .notDetermined, .authorizedWhenInUse:
            // 第一次要会先给「使用期间」，已经是「使用期间」的再要一次会弹升级窗。
            // 升级窗每个安装只弹一次，之后调用不会再有反应——所以必须等状态真的变了，
            // 不能拿「状态不是 notDetermined」当已答复。
            locationManager.requestAlwaysAuthorization()
            await waitForLocationChange(before)
        default:
            break
        }

        locationStatus = locationManager.authorizationStatus
        accuracyAuthorization = locationManager.accuracyAuthorization
    }

    /// 等到状态和请求前不一样为止（最长约 6 秒）
    private func waitForLocationChange(_ before: CLAuthorizationStatus, timeout: Int = 12) async {
        pollTask?.cancel()
        for _ in 0..<timeout {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if locationManager.authorizationStatus != before { return }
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

    // MARK: - 「授权」按钮该干什么
    //
    // 系统授权框只在「从没问过」的时候才会弹。用户拒绝过、或者被家长控制
    // 之类的限制挡住之后，再调 request 不会有任何反应——按钮看起来就是「点了没反应」。
    // 所以这两个入口统一判断：没问过去弹框，问过了只能去设置。

    func requestLocationAccess() async {
        if locationStatus == .notDetermined {
            await requestLocation()
        } else {
            openSettings()
        }
    }

    func requestPhotosAccess() async {
        if photoStatus == .notDetermined {
            await requestPhotos()
        } else {
            openSettings()
        }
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
