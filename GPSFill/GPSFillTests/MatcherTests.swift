import XCTest
@testable import GPSFill

final class MatcherTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func anchor(minutes: Double,
                        lat: Double = 30.25,
                        lon: Double = 120.14,
                        accuracy: Double = 10) -> GPSFill.AnchorPoint {
        GPSFill.AnchorPoint(timestamp: base.addingTimeInterval(minutes * 60),
                    latitude: lat,
                    longitude: lon,
                    horizontalAccuracy: accuracy,
                    source: .significantChange)
    }

    func testEmptyAnchorsIsNone() {
        XCTAssertEqual(GPSFill.Matcher(anchors: []).match(base).confidence, .none)
    }

    /// 在同一个地方待够 5 分钟以上，落在停留段里 → 高置信
    func testStayIsHigh() {
        let anchors = (0...6).map { anchor(minutes: Double($0)) }
        let result = GPSFill.Matcher(anchors: anchors).match(base.addingTimeInterval(3 * 60))
        XCTAssertEqual(result.confidence, .high)
        XCTAssertNotNil(result.latitude)
    }

    /// 前后两个点间隔不到 5 分钟 → 插值，高置信
    func testInterpolationBetweenTwoAnchors() {
        let anchors = [anchor(minutes: 0, lat: 30.250, lon: 120.140),
                       anchor(minutes: 3, lat: 30.251, lon: 120.142)]
        let result = GPSFill.Matcher(anchors: anchors).match(base.addingTimeInterval(90))
        XCTAssertEqual(result.confidence, .high)
        XCTAssertEqual(result.latitude ?? 0, 30.2505, accuracy: 0.0006)
        XCTAssertEqual(result.longitude ?? 0, 120.1410, accuracy: 0.0006)
    }

    /// 只有一个点，但差得不多 → 中置信
    func testNearbySingleAnchorIsMedium() {
        let result = GPSFill.Matcher(anchors: [anchor(minutes: 0)]).match(base.addingTimeInterval(60))
        XCTAssertEqual(result.confidence, .medium)
    }

    /// 差了一小时 → 无轨迹
    func testFarAwayIsNone() {
        let result = GPSFill.Matcher(anchors: [anchor(minutes: 0)]).match(base.addingTimeInterval(3600))
        XCTAssertEqual(result.confidence, .none)
    }

    /// 精度太差的点不参与匹配（>500m 直接丢弃）
    func testInvalidAccuracyIsIgnored() {
        let result = GPSFill.Matcher(anchors: [anchor(minutes: 0, accuracy: 900)]).match(base)
        XCTAssertEqual(result.confidence, .none)
    }
}
