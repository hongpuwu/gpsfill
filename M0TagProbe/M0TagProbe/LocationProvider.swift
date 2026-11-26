import Foundation
import CoreLocation

/// 极简的定位封装：申请权限 + 取一次当前位置。
/// M0 只验证“能把坐标写进去”，不涉及后台采集。
final class LocationProvider: NSObject, CLLocationManagerDelegate {

    private let manager = CLLocationManager()
    private var authContinuation: CheckedContinuation<CLAuthorizationStatus, Never>?
    private var fixContinuation: CheckedContinuation<CLLocation, Error>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    var status: CLAuthorizationStatus { manager.authorizationStatus }

    /// 申请「使用期间」定位权限
    func requestAuthorization() async -> CLAuthorizationStatus {
        if manager.authorizationStatus != .notDetermined {
            return manager.authorizationStatus
        }
        return await withCheckedContinuation { cont in
            authContinuation = cont
            manager.requestWhenInUseAuthorization()
        }
    }

    /// 取一次当前位置，超时抛错
    func currentLocation(timeout: TimeInterval = 12) async throws -> CLLocation {
        try await withCheckedThrowingContinuation { cont in
            fixContinuation = cont
            manager.requestLocation()

            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self, let pending = self.fixContinuation else { return }
                self.fixContinuation = nil
                pending.resume(throwing: NSError(
                    domain: "M0",
                    code: 3,
                    userInfo: [NSLocalizedDescriptionKey: "定位超时（\(Int(timeout)) 秒）。检查是否允许了定位。"]
                ))
            }
        }
    }

    // MARK: - CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager.authorizationStatus != .notDetermined,
              let cont = authContinuation else { return }
        authContinuation = nil
        cont.resume(returning: manager.authorizationStatus)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last, let cont = fixContinuation else { return }
        fixContinuation = nil
        cont.resume(returning: loc)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard let cont = fixContinuation else { return }
        fixContinuation = nil
        cont.resume(throwing: error)
    }
}
