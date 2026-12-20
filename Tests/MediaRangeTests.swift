import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import Cloudora

final class MediaRangeTests: XCTestCase {
    func testRangeRequestAndPartialResponse() throws {
        let url = try XCTUnwrap(URL(string: "https://example.org/media.mp4"))
        let slice = try MediaRange(first: 240, length: 60, toEnd: false)
        XCTAssertEqual(slice.header, "bytes=240-299")
        var request = URLRequest(url: url)
        slice.apply(to: &request, revision: StrongETag("\"revision\""))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept-Encoding"), "identity")
        XCTAssertEqual(request.value(forHTTPHeaderField: "If-Match"), "\"revision\"")
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 206, httpVersion: nil,
            headerFields: ["Content-Range": "bytes 240-259/260", "Content-Length": "20", "Content-Type": "video/mp4"]))
        let part = try slice.validate(response)
        XCTAssertEqual(part.bytes, 20)
        XCTAssertEqual(part.length, 260)
        XCTAssertEqual(part.mime, "video/mp4")
        let tail = try MediaRange(first: 240, length: nil, toEnd: true)
        XCTAssertEqual(tail.header, "bytes=240-")
        XCTAssertEqual(try tail.validate(response).bytes, 20)
    }

    func testRejectsFullResponseCompressedOrMismatchedRange() throws {
        let url = try XCTUnwrap(URL(string: "https://example.org/media.mp4"))
        let slice = try MediaRange(first: 10, length: 4, toEnd: false)
        let full = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [:]))
        XCTAssertThrowsError(try slice.validate(full))
        for fields in [
            ["Content-Range": "bytes 0-3/500"],
            ["Content-Range": "bytes 10-13/500", "Content-Encoding": "gzip"],
            ["Content-Range": "bytes 10-13/500", "Content-Length": "500"],
            ["Content-Range": "bytes 10-13/*"]
        ] {
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 206, httpVersion: nil, headerFields: fields))
            XCTAssertThrowsError(try slice.validate(response))
        }
        XCTAssertThrowsError(try MediaRange(first: Int64.max, length: 2, toEnd: false))
    }

    func testAudioQueueKeepsListingOrderAndStartsAtTheRequestedTrack() {
        let first = entry("/a.wav")
        let middle = entry("/b.m4a", revision: "v2")
        let last = entry("/c.mp3")
        let listing = [first, entry("/clip.mov"), entry("/folder.wav", folder: true),
                       entry(middle.path, revision: "v1"), entry("/notes.txt"), last]
        var queue = PlaybackQueue(startingWith: middle, in: listing)
        XCTAssertEqual(queue.tracks.map(\.path), [first.path, middle.path, last.path])
        XCTAssertEqual(queue.current, middle)
        XCTAssertTrue(queue.hasPrevious)
        XCTAssertTrue(queue.hasNext)
        XCTAssertFalse(queue.select(-1))
        XCTAssertFalse(queue.select(queue.tracks.count))
        XCTAssertTrue(queue.select(queue.index + 1))
        XCTAssertEqual(queue.current, last)
        XCTAssertFalse(queue.hasNext)
        XCTAssertTrue(queue.select(0))
        XCTAssertFalse(queue.hasPrevious)
        XCTAssertFalse(queue.select(0))
    }

    func testVideoAndAudioOutsideTheListingStaySingleItems() {
        let audio = entry("/folder/music.wav")
        let movie = entry("/movie.mp4")
        let listing = [entry("/other.wav"), movie]
        XCTAssertEqual(PlaybackQueue(startingWith: audio, in: listing).tracks, [audio])
        XCTAssertEqual(PlaybackQueue(startingWith: movie, in: listing).tracks, [movie])
    }

    private func entry(_ path: String, folder: Bool = false, revision: String = "") -> Entry {
        Entry(path: path, folder: folder, size: 0, mime: "", modified: nil, favorite: false, etag: revision)
    }

    func testPlaybackPositionMatchesTheFileRevision() {
        let old = PlaybackBookmark(path: "/video.mp4", mime: "video/mp4", revision: "v1", seconds: 42, updated: Date(), completed: false)
        XCTAssertEqual(old.position(for: old.entry), 42)
        let updated = Entry(path: old.path, folder: false, size: 100, mime: old.mime, modified: nil,
                            favorite: false, etag: "v2")
        XCTAssertEqual(old.position(for: updated), 0)
        XCTAssertEqual(old.entry.mediaKind, .video)
    }
}
