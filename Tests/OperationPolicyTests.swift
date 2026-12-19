import XCTest
@testable import Cloudora

final class OperationPolicyTests: XCTestCase {
    func testSchedulingProtectsFoldersAndKeepsDisjointTransfersConcurrent() {
        let read = OperationAccess.file(path: "/Docs/tekst.txt", writing: false)
        XCTAssertTrue(OperationAccess.file(path: "/Docs/tekst.txt", writing: false).canStart(while: [read], limit: 2))
        XCTAssertFalse(OperationAccess.file(path: "/docs", writing: true).canStart(while: [read], limit: 3))
        XCTAssertFalse(OperationAccess.file(path: "/DOCS/TEKST.txt", writing: true).canStart(while: [read], limit: 3))
        XCTAssertTrue(OperationAccess.file(path: "/Docs-Archive/tekst.txt", writing: true).canStart(while: [read], limit: 2))
        XCTAssertFalse(OperationAccess.exclusive.canStart(while: [read], limit: 3))
        XCTAssertFalse(read.canStart(while: [.exclusive], limit: 3))
        XCTAssertFalse(read.canStart(while: [read, read, read], limit: 99))
    }

    func testRateAndETAComeFromMeasuredBytes() {
        let progress = OperationProgress(completed: 25, total: 100, delta: 10, seconds: 2)
        XCTAssertEqual(progress.fraction, 0.25)
        XCTAssertEqual(progress.rate, 5)
        XCTAssertEqual(progress.remaining, 15)
        let unknown = OperationProgress(completed: 25, total: -1, delta: 10, seconds: 0)
        XCTAssertNil(unknown.fraction)
        XCTAssertNil(unknown.remaining)
        XCTAssertEqual(unknown.rate, 0)
        XCTAssertEqual(OperationProgress(completed: 100, total: 90, delta: 5, seconds: 1).fraction, 1)
    }
}
