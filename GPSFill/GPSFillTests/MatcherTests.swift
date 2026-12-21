import XCTest
@testable import GPSFill

final class MatcherTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func anchor(minutes: Double,
                        lat: Double = 30.25,
                        lon: Double = 120.14,
                        accuracy: Double = 10,
                        source: GPSFill.AnchorSource = .significantChange) -> GPSFill.AnchorPoint {
        GPSFill.AnchorPoint(timestamp: base.addingTimeInterval(minutes * 60),
                    latitude: lat,
                    longitude: lon,
                    horizontalAccuracy: accuracy,
                    source: source)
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

    /// 原地待两小时不动，标准模式中间不会有点；同一地点的停留段仍要连起来
    func testLongStationaryGapStillFormsStay() {
        let anchors = [anchor(minutes: 0), anchor(minutes: 10),
                       anchor(minutes: 130), anchor(minutes: 140)]
        let result = GPSFill.Matcher(anchors: anchors).match(base.addingTimeInterval(70 * 60))
        XCTAssertEqual(result.confidence, .high)
        XCTAssertEqual(result.latitude ?? 0, 30.25, accuracy: 0.0001)
        XCTAssertEqual(result.longitude ?? 0, 120.14, accuracy: 0.0001)
    }

    /// 空档两端的锚点已经偏离 50m 以上，不能当成同一段停留
    func testLongGapWithDifferentEndpointsDoesNotBridge() {
        let anchors = [anchor(minutes: 0), anchor(minutes: 10),
                       anchor(minutes: 130, lat: 30.2506), anchor(minutes: 140, lat: 30.2506)]
        let result = GPSFill.Matcher(anchors: anchors).match(base.addingTimeInterval(70 * 60))
        XCTAssertEqual(result.confidence, .none)
    }

    /// 8 小时的锚点空档仍桥接为同一段停留
    func testEightHourStationaryGapStillFormsStay() {
        let anchors = [anchor(minutes: 0), anchor(minutes: 10),
                       anchor(minutes: 490), anchor(minutes: 500)]
        let result = GPSFill.Matcher(anchors: anchors).match(base.addingTimeInterval(250 * 60))
        XCTAssertEqual(result.confidence, .high)
        XCTAssertEqual(result.latitude ?? 0, 30.25, accuracy: 0.0001)
        XCTAssertEqual(result.longitude ?? 0, 120.14, accuracy: 0.0001)
    }

    /// 在一处待一整天、恰好 24 小时没有新锚点，仍算同一段停留
    func testWholeDayStationaryGapStillFormsStay() {
        let anchors = [anchor(minutes: 0), anchor(minutes: 10),
                       anchor(minutes: 1450), anchor(minutes: 1460)]
        let result = GPSFill.Matcher(anchors: anchors).match(base.addingTimeInterval(720 * 60))
        XCTAssertEqual(result.confidence, .high)
        XCTAssertEqual(result.latitude ?? 0, 30.25, accuracy: 0.0001)
        XCTAssertEqual(result.longitude ?? 0, 120.14, accuracy: 0.0001)
    }

    /// 超过 24 小时的锚点空档不桥接
    func testGapLongerThanBridgeLimitIsNotStay() {
        let anchors = [anchor(minutes: 0), anchor(minutes: 10),
                       anchor(minutes: 1451), anchor(minutes: 1461)]
        let result = GPSFill.Matcher(anchors: anchors).match(base.addingTimeInterval(720 * 60))
        XCTAssertEqual(result.confidence, .none)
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

    /// 相册里带定位的照片可以当参考锚点
    func testPhotoReferenceAnchorMatches() {
        let photo = anchor(minutes: 1, lat: 30.3, lon: 120.2,
                           source: .photoReference)
        let result = GPSFill.Matcher(anchors: [photo]).match(base.addingTimeInterval(60))
        XCTAssertEqual(result.confidence, .medium)
        XCTAssertEqual(result.latitude ?? 0, 30.3, accuracy: 0.0001)
        XCTAssertEqual(result.longitude ?? 0, 120.2, accuracy: 0.0001)
    }

    /// 共享 iCloud 里另一台设备的参考照片，不能切断本机轨迹的停留段
    func testTrackStaySurvivesConflictingPhotoReference() {
        let track = [anchor(minutes: 0), anchor(minutes: 10),
                     anchor(minutes: 1450), anchor(minutes: 1460)]
        let otherDevicePhoto = anchor(minutes: 200, lat: 30.30, lon: 120.20,
                                      source: .photoReference)
        let matcher = GPSFill.MediaMatcher.matcher(trackAnchors: track,
                                                   photoAnchors: [otherDevicePhoto])
        let result = GPSFill.MediaMatcher.match(date: base.addingTimeInterval(720 * 60),
                                                with: matcher,
                                                offsetMinutes: 0)
        XCTAssertEqual(result.confidence, .high)
        XCTAssertEqual(result.latitude ?? 0, 30.25, accuracy: 0.0001)
        XCTAssertEqual(result.longitude ?? 0, 120.14, accuracy: 0.0001)
    }

    /// 只要本机轨迹有可用结果，就优先于参考照片的高置信结果
    func testTrackMediumTakesPriorityOverPhotoHigh() {
        let track = anchor(minutes: 0, lat: 30.25, lon: 120.14)
        let photos = [anchor(minutes: -1, lat: 30.30, lon: 120.20, source: .photoReference),
                      anchor(minutes: 1, lat: 30.30, lon: 120.20, source: .photoReference)]
        let matcher = GPSFill.MediaMatcher.matcher(trackAnchors: [track],
                                                   photoAnchors: photos)
        let result = GPSFill.MediaMatcher.match(date: base.addingTimeInterval(30),
                                                with: matcher,
                                                offsetMinutes: 0)
        XCTAssertEqual(result.confidence, .medium)
        XCTAssertEqual(result.latitude ?? 0, 30.25, accuracy: 0.0001)
        XCTAssertEqual(result.longitude ?? 0, 120.14, accuracy: 0.0001)
    }

    /// 本机轨迹没有结果时，相册参考仍然兜底
    func testPhotoReferenceIsFallbackWhenTrackHasNoMatch() {
        let track = anchor(minutes: 60, lat: 30.25, lon: 120.14)
        let photos = [anchor(minutes: -1, lat: 30.30, lon: 120.20, source: .photoReference),
                      anchor(minutes: 1, lat: 30.30, lon: 120.20, source: .photoReference)]
        let matcher = GPSFill.MediaMatcher.matcher(trackAnchors: [track],
                                                   photoAnchors: photos)
        let result = GPSFill.MediaMatcher.match(date: base,
                                                with: matcher,
                                                offsetMinutes: 0)
        XCTAssertEqual(result.confidence, .high)
        XCTAssertEqual(result.latitude ?? 0, 30.30, accuracy: 0.0001)
        XCTAssertEqual(result.longitude ?? 0, 120.20, accuracy: 0.0001)
    }

    /// 相机时间慢了 7 小时：照片时间 +7 小时后再和轨迹对齐
    func testTimeOffsetAlignsPhotoWithTrack() {
        let matcher = GPSFill.MediaMatcher.matcher(trackAnchors: [anchor(minutes: 7 * 60)],
                                                   photoAnchors: [])
        XCTAssertEqual(GPSFill.MediaMatcher.match(date: base,
                                                  with: matcher,
                                                  offsetMinutes: 0).confidence,
                       .none)
        let aligned = GPSFill.MediaMatcher.match(date: base,
                                                 with: matcher,
                                                 offsetMinutes: 7 * 60)
        XCTAssertEqual(aligned.confidence, .medium)
        XCTAssertEqual(aligned.latitude ?? 0, 30.25, accuracy: 0.0001)
    }

    /// 时间偏移只移动待补照片，带位置的参考照片保持原时间
    func testTimeOffsetCalibratesAgainstPhotoReference() {
        let reference = anchor(minutes: 60, lat: 31.0, lon: 121.0,
                               source: .photoReference)
        let matcher = GPSFill.MediaMatcher.matcher(trackAnchors: [],
                                                   photoAnchors: [reference])
        XCTAssertEqual(GPSFill.MediaMatcher.match(date: base,
                                                  with: matcher,
                                                  offsetMinutes: 0).confidence,
                       .none)
        let aligned = GPSFill.MediaMatcher.match(date: base,
                                                 with: matcher,
                                                 offsetMinutes: 60)
        XCTAssertNotEqual(aligned.confidence, .none)
        XCTAssertEqual(aligned.latitude ?? 0, 31.0, accuracy: 0.0001)
    }

    func testTimeOffsetClamped() {
        XCTAssertEqual(GPSFill.TimeOffset.clamped(10_000), 24 * 60)
        XCTAssertEqual(GPSFill.TimeOffset.clamped(-10_000), -24 * 60)
        XCTAssertEqual(GPSFill.TimeOffset.clamped(30), 30)
    }
}
