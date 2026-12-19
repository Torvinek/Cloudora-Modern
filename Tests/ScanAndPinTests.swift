import Foundation
import XCTest
@testable import Cloudora

final class ScanAndPinTests: XCTestCase {
    func testPinFormattingAndRetryLimits() {
        XCTAssertEqual(PinCode.digits("000 123x456"), "000123")
        XCTAssertTrue(PinCode.valid("000123"))
        XCTAssertFalse(PinCode.valid("12345"))
        XCTAssertFalse(PinCode.valid("１２３４５６"))
        XCTAssertTrue(PinCode.matches("000123", "000123"))
        XCTAssertFalse(PinCode.matches("000124", "000123"))
        XCTAssertEqual(PinCode.delay(after: 4), 0)
        XCTAssertEqual(PinCode.delay(after: 5), 30)
        XCTAssertEqual(PinCode.delay(after: 15), 300)
    }

    func testCropAndQuarterTurnGeometry() {
        let crop = ScanCrop(left: 0.1, top: 0.2, right: 0.1, bottom: 0.2)
        XCTAssertEqual(crop.pixels(width: 1000, height: 1000), CGRect(x: 100, y: 200, width: 800, height: 600))
        let limited = ScanCrop(left: 2, top: -1, right: 1, bottom: 0.2).normalized
        XCTAssertEqual(limited.width, 0.1, accuracy: 0.00001)
        XCTAssertEqual(limited.minY, 0)
        let portrait = ScanLayout.placement(width: 1200, height: 1600, quarterTurns: 0)
        let rotated = ScanLayout.placement(width: 1200, height: 1600, quarterTurns: 1)
        XCTAssertEqual(portrait.page.width, 595)
        XCTAssertEqual(rotated.page.width, 842)
        XCTAssertEqual(portrait.image.size, rotated.image.size)
        XCTAssertEqual(rotated.image.midX, 0)
        XCTAssertEqual(rotated.image.midY, 0)
    }
}
