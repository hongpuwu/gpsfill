import SwiftUI
import MapKit
import CoreLocation
import SwiftData

// MARK: - 选中的地点

struct PickedPlace: Identifiable, Sendable {
    let id = UUID()
    var name: String
    var address: String
    var latitude: Double
    var longitude: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var displayText: String {
        address.isEmpty ? name : address
    }
}

// MARK: - 选点页

struct PlacePickerView: View {

    /// 打开时镜头对准哪
    let initialCenter: CLLocationCoordinate2D?
    /// 会应用到几个文件
    let count: Int
    let onPick: (PickedPlace) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = PlacePickerModel()

    @State private var camera: MapCameraPosition = .automatic
    @State private var frequent: [FrequentPlace] = []
    /// 订阅地名缓存，地名解析完成时 chip 才会刷新
    @ObservedObject private var places = PlaceNameCache.shared
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                map

                VStack(spacing: 0) {
                    searchBar

                    if !frequent.isEmpty, !searchFocused {
                        frequentRow
                    }

                    if searchFocused, !model.query.isEmpty {
                        resultList
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                bottomCard
            }
            .navigationTitle("指定地点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
            .task {
                loadFrequentPlaces()

                if case .automatic = camera {
                    if let center = initialCenter {
                        camera = .region(Self.nearbyRegion(center))
                    } else {
                        // 没有轨迹就先用当前位置，别让人从全国地图上找
                        camera = .userLocation(followsHeading: false, fallback: .region(Self.countryRegion))
                    }
                }
                model.prepare(center: initialCenter)
            }
        }
    }

    private func loadFrequentPlaces() {
        let context = ModelContext(Persistence.shared.container)
        let descriptor = FetchDescriptor<Anchor>(sortBy: [SortDescriptor(\.timestamp, order: .forward)])
        let anchors = (try? context.fetch(descriptor)) ?? []
        frequent = FrequentPlaces.compute(from: anchors.map(\.point))
    }

    private static func nearbyRegion(_ center: CLLocationCoordinate2D) -> MKCoordinateRegion {
        MKCoordinateRegion(center: center,
                           latitudinalMeters: 1200,
                           longitudinalMeters: 1200)
    }

    private static let countryRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 30.5, longitude: 116.0),
        span: MKCoordinateSpan(latitudeDelta: 16, longitudeDelta: 16)
    )

    // MARK: - 地图

    private var map: some View {
        Map(position: $camera)
        .mapStyle(.standard(pointsOfInterest: .all))
        .onMapCameraChange(frequency: .onEnd) { context in
            model.cameraDidMove(to: context.camera.centerCoordinate,
                                latitudeSpan: context.region.span.latitudeDelta)
        }
        .overlay {
            // 准星：拖地图对准它
            Image(systemName: "plus")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.red)
                .padding(7)
                .background(.thinMaterial, in: Circle())
                .shadow(radius: 3, y: 1)
                .padding(.bottom, 8)
                .allowsHitTesting(false)
        }
        .ignoresSafeArea(edges: .bottom)
    }

    // MARK: - 常去地点

    private var frequentRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(frequent) { place in
                    Button {
                        camera = .region(MKCoordinateRegion(center: place.coordinate,
                                                            latitudinalMeters: 400,
                                                            longitudinalMeters: 400))
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: place.days >= 3 ? "house.fill" : "mappin.circle.fill")
                                .font(.caption)
                            Text(placeTitle(place))
                                .font(.footnote.weight(.medium))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
        }
    }

    private func placeTitle(_ place: FrequentPlace) -> String {
        if let name = places.name(latitude: place.latitude, longitude: place.longitude) {
            return name
        }
        places.request(latitude: place.latitude, longitude: place.longitude)
        return "去过 \(place.days) 天的地方"
    }

    // MARK: - 搜索

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField("搜地名，比如「杭州西湖」", text: $model.query)
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit {
                    Task { await model.search() }
                }

            if !model.query.isEmpty {
                Button {
                    model.clearQuery()
                    searchFocused = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            } else if model.isSearching {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .shadow(radius: 4, y: 2)
    }

    @ViewBuilder
    private var resultList: some View {
        VStack(spacing: 0) {
            if model.isSearching {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("搜索中…").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            } else if model.results.isEmpty {
                Text(model.didSearch ? "没搜到，换个说法试试" : "输入地名后按搜索")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(model.results, id: \.self) { item in
                            Button {
                                searchFocused = false
                                model.clearQuery()
                                model.focus(on: item, camera: $camera)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.name ?? "未命名地点")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                    if let subtitle = item.placemark.title, !subtitle.isEmpty {
                                        Text(subtitle)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)

                                Divider().padding(.leading, 14)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .shadow(radius: 4, y: 2)
    }

    // MARK: - 底部确认

    private var bottomCard: some View {
        VStack(spacing: 12) {
            if model.isZoomedOut {
                HStack(spacing: 8) {
                    Image(systemName: "plus.magnifyingglass")
                        .foregroundStyle(.secondary)
                    Text("先把地图放大到能看清街道，再对准位置")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
            } else if let picked = model.picked {
                VStack(alignment: .leading, spacing: 4) {
                    Text(picked.name)
                        .font(.headline)
                        .lineLimit(1)
                    Text(picked.displayText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 8) {
                    Text("将应用到 \(count) 个文件")
                    Text("·")
                    Text(String(format: "%.5f, %.5f", picked.latitude, picked.longitude))
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    onPick(picked)
                    dismiss()
                } label: {
                    Text("把 \(count) 个补到这里")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(count == 0)
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(model.isResolving ? "正在认这个位置…" : "拖动地图，把准星对准目标位置")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(12)
    }
}

// MARK: - 选点的状态机

@MainActor
final class PlacePickerModel: ObservableObject {

    @Published var query = ""
    @Published private(set) var results: [MKMapItem] = []
    @Published private(set) var picked: PickedPlace?
    @Published private(set) var isSearching = false
    @Published private(set) var isResolving = false
    @Published private(set) var didSearch = false
    @Published private(set) var isZoomedOut = false

    /// 纬度跨度大于这个数就算「看得太远」，不给选
    private static let maxSpan: Double = 1.2

    private var resolveTask: Task<Void, Never>?
    private var lastResolved: CLLocationCoordinate2D?

    func prepare(center: CLLocationCoordinate2D?) {
        guard let center else { return }
        cameraDidMove(to: center, latitudeSpan: 0.01)
    }

    // MARK: 搜索

    func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isSearching = true
        didSearch = true
        defer { isSearching = false }

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        // 在中国区优先给中文结果
        request.region = MKCoordinateRegion(center: lastResolved ?? CLLocationCoordinate2D(latitude: 39.9, longitude: 116.4),
                                            span: MKCoordinateSpan(latitudeDelta: 20, longitudeDelta: 20))

        do {
            let response = try await MKLocalSearch(request: request).start()
            results = Array(response.mapItems.prefix(12))
        } catch {
            results = []
        }
    }

    func clearQuery() {
        query = ""
        results = []
        didSearch = false
    }

    func focus(on item: MKMapItem, camera: Binding<MapCameraPosition>) {
        camera.wrappedValue = .region(MKCoordinateRegion(center: item.placemark.coordinate,
                                                         latitudinalMeters: 900,
                                                         longitudinalMeters: 900))
    }

    // MARK: 拖动地图

    func cameraDidMove(to coordinate: CLLocationCoordinate2D, latitudeSpan: Double) {
        // 看得太远的时候不给结果，免得在全国地图上随手定一个城市
        if latitudeSpan > Self.maxSpan {
            isZoomedOut = true
            picked = nil
            resolveTask?.cancel()
            return
        }
        isZoomedOut = false

        // 挪得很少就不重新查，省得一路刷
        if let last = lastResolved, distance(last, coordinate) < 8 { return }
        lastResolved = coordinate
        resolveTask?.cancel()

        let target = coordinate
        resolveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.resolve(target)
        }
    }

    private func resolve(_ coordinate: CLLocationCoordinate2D) async {
        isResolving = true
        defer { isResolving = false }

        let geocoder = CLGeocoder()
        do {
            let marks = try await geocoder.reverseGeocodeLocation(
                CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude),
                preferredLocale: Locale(identifier: "zh_Hans_CN")
            )
            guard let mark = marks.first else {
                pickFallback(coordinate)
                return
            }

            let name = mark.name ?? mark.areasOfInterest?.first ?? mark.locality ?? "地图选点"
            let address = [
                mark.administrativeArea,
                mark.locality,
                mark.subLocality,
                mark.thoroughfare
            ]
            .compactMap { $0 }
            .reduce(into: [String]()) { parts, part in
                if parts.last != part { parts.append(part) }
            }
            .joined(separator: "")

            picked = PickedPlace(name: name,
                                 address: address.isEmpty ? name : address,
                                 latitude: coordinate.latitude,
                                 longitude: coordinate.longitude)
        } catch {
            pickFallback(coordinate)
        }
    }

    private func pickFallback(_ coordinate: CLLocationCoordinate2D) {
        picked = PickedPlace(name: String(format: "%.4f, %.4f", coordinate.latitude, coordinate.longitude),
                             address: "地图选点",
                             latitude: coordinate.latitude,
                             longitude: coordinate.longitude)
    }

    private func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }
}

// MARK: - 常去地点

/// 从轨迹里聚类出来的「老去的地方」。
/// 不用用户手动收藏，也不需要联网——纯粹从自己的轨迹点推。
struct FrequentPlace: Identifiable, Sendable {
    let latitude: Double
    let longitude: Double
    /// 在这片区域一共待了多久（分钟）
    let dwellMinutes: Int
    /// 有记录的天数
    let days: Int
    let lastSeen: Date
    let sampleCount: Int

    var id: String { String(format: "%.4f,%.4f", latitude, longitude) }
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

enum FrequentPlaces {

    /// 300 米内算同一个地方；累计停留 20 分钟以上才算「常去」
    private static let radius: Double = 300
    private static let minDwell: TimeInterval = 20 * 60
    /// 两次记录间隔超过 30 分钟就不算连续停留
    private static let maxGap: TimeInterval = 30 * 60

    static func compute(from anchors: [AnchorPoint], limit: Int = 5) -> [FrequentPlace] {
        let points = anchors.filter(\.isValid).sorted { $0.timestamp < $1.timestamp }
        guard points.count >= 2 else { return [] }

        // 贪心聚类：拿第一个点当种子，把附近还没归类的都吸进来
        var remaining = points
        var clusters: [[AnchorPoint]] = []

        while let seed = remaining.first {
            var cluster = [seed]
            remaining.removeFirst()
            var index = 0
            while index < remaining.count {
                if distance(seed, remaining[index]) <= radius {
                    cluster.append(remaining.remove(at: index))
                } else {
                    index += 1
                }
            }
            clusters.append(cluster)
        }

        var places: [FrequentPlace] = []
        for cluster in clusters {
            guard cluster.count >= 2 else { continue }

            let sorted = cluster.sorted { $0.timestamp < $1.timestamp }
            var dwell: TimeInterval = 0
            for i in 1..<sorted.count {
                let gap = sorted[i].timestamp.timeIntervalSince(sorted[i - 1].timestamp)
                dwell += min(gap, maxGap)
            }
            guard dwell >= minDwell else { continue }

            let count = Double(sorted.count)
            let lat = sorted.reduce(0) { $0 + $1.latitude } / count
            let lon = sorted.reduce(0) { $0 + $1.longitude } / count
            let days = Set(sorted.map { Calendar.current.startOfDay(for: $0.timestamp) }).count

            places.append(FrequentPlace(latitude: lat,
                                        longitude: lon,
                                        dwellMinutes: Int(dwell / 60),
                                        days: days,
                                        lastSeen: sorted.last?.timestamp ?? Date(),
                                        sampleCount: sorted.count))
        }

        return places
            .sorted { $0.dwellMinutes > $1.dwellMinutes }
            .prefix(limit)
            .map { $0 }
    }

    private static func distance(_ a: AnchorPoint, _ b: AnchorPoint) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }
}
