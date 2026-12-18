import XCTest
@testable import GPSFill

final class QuotaTests: XCTestCase {

    func testFreeRemaining() {
        XCTAssertEqual(FreeQuota.remaining(used: 0, isPro: false), 100)
        XCTAssertEqual(FreeQuota.remaining(used: 60, isPro: false), 40)
        XCTAssertEqual(FreeQuota.remaining(used: 150, isPro: false), 0)
    }

    func testProIsUnlimited() {
        XCTAssertEqual(FreeQuota.remaining(used: 999, isPro: true), .max)
    }

    func testCanFillBoundary() {
        XCTAssertTrue(FreeQuota.canFill(40, used: 60, isPro: false))
        XCTAssertFalse(FreeQuota.canFill(41, used: 60, isPro: false))
        XCTAssertFalse(FreeQuota.canFill(1, used: 100, isPro: false))
        XCTAssertTrue(FreeQuota.canFill(1000, used: 100, isPro: true))
    }
}
