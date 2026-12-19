import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import Cloudora

final class ScanAndPinTests: XCTestCase {
    func testBiometricsAreOfferedOnceThenPIN() {
        var prompt = PinPromptState()
        prompt.beginLock(enrolled: true)
        XCTAssertFalse(prompt.offersPIN)
        XCTAssertTrue(prompt.claimAutomaticAttempt())
        XCTAssertFalse(prompt.claimAutomaticAttempt())
        prompt.revealPIN()
        XCTAssertTrue(prompt.offersPIN)
        XCTAssertFalse(prompt.claimAutomaticAttempt())
        prompt.beginLock(enrolled: false)
        XCTAssertTrue(prompt.offersPIN)
        XCTAssertFalse(prompt.claimAutomaticAttempt())
        prompt.beginLock(enrolled: true)
        XCTAssertTrue(prompt.claimAutomaticAttempt())
        prompt.deferAutomaticAttempt()
        XCTAssertTrue(prompt.claimAutomaticAttempt())
    }

    func testPinFormattingAndRetryLimits() {
        XCTAssertEqual(PinCode.digits("000 123x456"), "000123")
        XCTAssertTrue(PinCode.valid("000123"))
        XCTAssertFalse(PinCode.valid("12345"))
        XCTAssertFalse(PinCode.valid("１２３４５６"))
        XCTAssertTrue(PinCode.matches("000123", "000123"))
        XCTAssertFalse(PinCode.matches("000124", "000123"))
        var entered = ""
        for digit in [0, 0, 0, 1, 2, 3, 9, -1, 10] { PinCode.append(digit, to: &entered) }
        XCTAssertEqual(entered, "000123")
        XCTAssertEqual(PinCode.delay(after: 4), 0)
        XCTAssertEqual(PinCode.delay(after: 5), 30)
        XCTAssertEqual(PinCode.delay(after: 15), 300)
    }

    #if canImport(CoreGraphics) && canImport(ImageIO)
    func testPDFHasTwoPagesWithRotatedLayout() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let context = try XCTUnwrap(CGContext(data: nil, width: 80, height: 120, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0.1, green: 0.5, blue: 0.9, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 80, height: 120))
        let image = try XCTUnwrap(context.makeImage())
        let source = folder.appendingPathComponent("source.jpg")
        try ScanPDF.writeJPEG(image, to: source, quality: 0.9)
        let first = ScanPage(file: source)
        var second = ScanPage(file: source)
        second.turns = 1
        second.crop.left = 0.1
        let target = folder.appendingPathComponent("output.pdf")
        var progress = [Int]()
        try ScanPDF.pdf(pages: [first, second], quality: .compact, to: target) { progress.append($0) }
        let pdf = try XCTUnwrap(CGPDFDocument(target as CFURL))
        XCTAssertEqual(pdf.numberOfPages, 2)
        XCTAssertEqual(pdf.page(at: 1)?.getBoxRect(.mediaBox).width, CGFloat(595))
        XCTAssertEqual(pdf.page(at: 2)?.getBoxRect(.mediaBox).width, CGFloat(842))
        XCTAssertEqual(progress, [1, 2])
    }
    #endif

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
