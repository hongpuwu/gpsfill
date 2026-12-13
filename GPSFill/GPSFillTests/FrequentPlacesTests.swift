import XCTest
@testable import GPSFill

final class FrequentPlacesTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func anchor(minutes: Double, lat: Double = 30.25, lon: Double = 120.14) -> GPSFill.AnchorPoint {
        GPSFill.AnchorPoint(timestamp: base.addingTimeInterval(minutes * 60),
                    latitude: lat,
                    longitude: lon,
                    horizontalAccuracy: 15,
                    source: .significantChange)
    }

    /// 同一地点两个小时的轨迹 → 算「常去」
    func testLongStayIsFrequent() {
        let anchors = (0...12).map { anchor(minutes: Double($0) * 10) }
        let places = GPSFill.FrequentPlaces.compute(from: anchors, now: base.addingTimeInterval(3 * 3600))
        XCTAssertEqual(places.count, 1)
        XCTAssertGreaterThanOrEqual(places[0].dwellMinutes, 20)
    }

    /// 路过两分钟 → 不算
    func testShortPassByIsNotFrequent() {
        let anchors = (0...2).map { anchor(minutes: Double($0)) }
        XCTAssertTrue(GPSFill.FrequentPlaces.compute(from: anchors, now: base.addingTimeInterval(3600)).isEmpty)
    }

    /// 30 天以前的点不参与
    func testOldAnchorsAreIgnored() {
        let old = [anchor(minutes: -60 * 24 * 60), anchor(minutes: -60 * 24 * 60 + 30)]
        XCTAssertTrue(GPSFill.FrequentPlaces.compute(from: old, now: base).isEmpty)
    }

    /// 两个离得很远的地方不该并成一个
    func testDistantPlacesStaySeparate() {
        var anchors = (0...4).map { anchor(minutes: Double($0) * 10) }
        anchors += (6...10).map { anchor(minutes: Double($0) * 10, lat: 31.20, lon: 121.40) }
        let places = GPSFill.FrequentPlaces.compute(from: anchors, now: base.addingTimeInterval(3 * 3600))
        XCTAssertEqual(places.count, 2)
    }
}
