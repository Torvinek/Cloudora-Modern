import Foundation
import XCTest
@testable import Cloudora

final class ZipArchiveTests: XCTestCase {
    func testUnicodeTreeRoundTrip() async throws {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        let source = staging.appendingPathComponent("source.txt")
        let bytes = Data(repeating: 65, count: 512 * 1024)
        try bytes.write(to: source)
        let zipped = staging.appendingPathComponent("test.zip")
        let writer = try ZipWriter(output: zipped)
        let progress = Progress(totalUnitCount: 0)
        try await writer.add(staging, as: "Zażółć", folder: true, cancellation: progress)
        try await writer.add(staging, as: "Zażółć/pusty", folder: true, cancellation: progress)
        try await writer.add(source, as: "Zażółć/tekst.txt", folder: false, cancellation: progress)
        await writer.close()
        let members = try ZipArchive.inspect(zipped, checkCancelled: {})
        XCTAssertEqual(members.map(\.path), ["Zażółć", "Zażółć/pusty", "Zażółć/tekst.txt"])
        let folder = staging.appendingPathComponent("unpacked")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        _ = try ZipArchive.extract(zipped, into: folder, cancellation: progress) { _, _ in }
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("Zażółć/tekst.txt")), bytes)
        XCTAssertTrue(fm.fileExists(atPath: folder.appendingPathComponent("Zażółć/pusty").path))
        progress.cancel()
        XCTAssertThrowsError(try ZipArchive.extract(zipped, into: folder, cancellation: progress) { _, _ in }) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testNamesRejectUnsafePathsAndCollisions() throws {
        for path in ["", "/root", "file/..", "file//name", "./test", "C:/file", "dir\\file"] {
            XCTAssertThrowsError(try ZipArchive.components(of: path, folder: false))
        }
        XCTAssertEqual(try ZipArchive.components(of: "Zażółć/Folder/", folder: true), ["Zażółć", "Folder"])
        var names = ZipArchive.Names()
        try names.insert(["Folder", "file"], folder: false, checkCancelled: {})
        try names.insert(["Folder"], folder: true, checkCancelled: {})
        XCTAssertThrowsError(try names.insert(["folder", "second"], folder: false, checkCancelled: {}))
        XCTAssertThrowsError(try names.insert(["Folder", "file"], folder: false, checkCancelled: {}))
        XCTAssertThrowsError(try names.insert(["Folder", "file", "child"], folder: false, checkCancelled: {}))
    }

    func testTruncatedArchiveRejected() async throws {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        let writer = try ZipWriter(output: output)
        await writer.close()
        let handle = try FileHandle(forWritingTo: output)
        try handle.truncate(atOffset: 12)
        try handle.close()
        XCTAssertThrowsError(try ZipArchive.inspect(output, checkCancelled: {}))
    }
}
