import Foundation
import CoreLocation
import Combine

/// 把坐标翻成地名，带缓存。
/// 全本地调用系统的 CLGeocoder，不接第三方地图，也不需要 API Key。
@MainActor
final class PlaceNameCache: ObservableObject {

    static let shared = PlaceNameCache()

    /// key -> 「杭州市 · 西湖区 · 北山街」
    @Published private(set) var names: [String: String] = [:]

    private let geocoder = CLGeocoder()
    private var inFlight: Set<String> = []
    private var pending: [(key: String, lat: Double, lon: Double)] = []
    private var isPumping = false

    private let storeURL = URL.applicationSupportDirectory.appending(path: "place-names.json")

    private init() {
        load()
    }

    /// 100 米左右归成同一个点，减少重复请求
    nonisolated static func key(latitude: Double, longitude: Double) -> String {
        String(format: "%.3f,%.3f", latitude, longitude)
    }

    func name(latitude: Double, longitude: Double) -> String? {
        names[Self.key(latitude: latitude, longitude: longitude)]
    }

    /// 请求一个地名；已缓存或已在排队就什么都不做
    func request(latitude: Double, longitude: Double) {
        let key = Self.key(latitude: latitude, longitude: longitude)
        guard names[key] == nil, !inFlight.contains(key) else { return }
        inFlight.insert(key)
        pending.append((key, latitude, longitude))
        pump()
    }

    private func pump() {
        guard !isPumping, !pending.isEmpty else { return }
        isPumping = true
        let job = pending.removeFirst()

        Task {
            var text: String?

            // 系统限流，两次之间稍微等一下
            try? await Task.sleep(nanoseconds: 400_000_000)

            if geocoder.isGeocoding {
                geocoder.cancelGeocode()
            }

            do {
                let placemarks = try await geocoder.reverseGeocodeLocation(
                    CLLocation(latitude: job.lat, longitude: job.lon),
                    preferredLocale: Locale(identifier: "zh_Hans_CN")
                )
                text = placemarks.first.flatMap(Self.format)
            } catch {
                text = nil
            }

            if let text {
                names[job.key] = text
                save()
            } else {
                // 查不到就退化成坐标，不要让行卡着
                names[job.key] = String(format: "%.3f, %.3f", job.lat, job.lon)
            }

            inFlight.remove(job.key)
            isPumping = false
            pump()
        }
    }

    // MARK: - 地名拼装

    private static func format(_ placemark: CLPlacemark) -> String? {
        var parts: [String] = []

        if let city = placemark.locality ?? placemark.administrativeArea, !city.isEmpty {
            parts.append(city)
        }
        if let district = placemark.subLocality, !district.isEmpty, !parts.contains(district) {
            parts.append(district)
        }

        let detail = placemark.name ?? placemark.thoroughfare
        if let detail, !detail.isEmpty, !parts.contains(detail) {
            parts.append(detail)
        }

        if parts.isEmpty {
            return placemark.areasOfInterest?.first ?? placemark.country
        }

        // 最多两段，太长在列表里放不下
        return parts.prefix(2).joined(separator: " · ")
    }

    // MARK: - 落盘

    private func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        names = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(names) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }
}
