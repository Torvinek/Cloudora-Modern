#if canImport(CryptoKit)
import Foundation
import XCTest
@testable import Cloudora

final class FileChecksumTests: XCTestCase {
    func testStandardDigestsAndComparison() throws {
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: local) }
        try Data("abc".utf8).write(to: local)
        let expected: [FileChecksum: String] = [
            .md5: "900150983cd24fb0d6963f7d28e17f72",
            .sha1: "a9993e364706816aba3e25717850c26c9cd0d89d",
            .sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            .sha512: "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f"
        ]
        for (algorithm, value) in expected {
            let actual = try algorithm.digest(of: local)
            XCTAssertEqual(actual, value)
            XCTAssertEqual(algorithm.compare(actual, with: value.uppercased() + "\n"), true)
            XCTAssertEqual(algorithm.compare(actual, with: String(repeating: "0", count: value.count)), false)
            XCTAssertNil(algorithm.compare(actual, with: "invalid"))
        }
    }

    func testHashSpansMultipleReads() throws {
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: local) }
        try Data(repeating: 97, count: 1_000_000).write(to: local)
        XCTAssertEqual(try FileChecksum.sha256.digest(of: local),
                       "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
    }
}
#endif
