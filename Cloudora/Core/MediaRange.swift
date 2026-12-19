import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum MediaProblem: Error, LocalizedError {
    case unavailable, invalidRange, changed

    var errorDescription: String? {
        switch self {
        case .unavailable: return tr("playerUnsupported")
        case .invalidRange: return tr("playerRangeUnavailable")
        case .changed: return tr("playerChanged")
        }
    }
}

struct MediaRange: Equatable {
    let first: Int64
    let last: Int64?

    init(first: Int64, length: Int?, toEnd: Bool) throws {
        guard first >= 0 else { throw MediaProblem.invalidRange }
        self.first = first
        if toEnd { last = nil }
        else {
            guard let length = length, length > 0 else { throw MediaProblem.invalidRange }
            let (lastByte, overflow) = first.addingReportingOverflow(Int64(length) - 1)
            guard !overflow else { throw MediaProblem.invalidRange }
            last = lastByte
        }
    }

    var header: String { "bytes=\(first)-" + (last.map(String.init) ?? "") }

    func apply(to request: inout URLRequest, revision: StrongETag?) {
        request.setValue(header, forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let revision = revision { request.setValue(revision.value, forHTTPHeaderField: "If-Match") }
    }

    func validate(_ response: URLResponse) throws -> MediaResponse {
        let status = try HTTP.check(response)
        guard status == 206, let response = response as? HTTPURLResponse,
              let value = response.value(forHTTPHeaderField: "Content-Range") else {
            throw MediaProblem.invalidRange
        }
        let encoding = response.value(forHTTPHeaderField: "Content-Encoding")?.lowercased()
        guard encoding == nil || encoding == "identity" else { throw MediaProblem.invalidRange }
        let units = value.split(whereSeparator: \.isWhitespace)
        guard units.count == 2, units[0].lowercased() == "bytes" else { throw MediaProblem.invalidRange }
        let fields = units[1].split(separator: "/", omittingEmptySubsequences: false)
        guard fields.count == 2, let total = Int64(fields[1]), total > 0 else { throw MediaProblem.invalidRange }
        let bounds = fields[0].split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2, let begin = Int64(bounds[0]), let end = Int64(bounds[1]),
              begin == first, end >= begin, end == min(last ?? total - 1, total - 1)
        else { throw MediaProblem.invalidRange }
        let count = end - begin + 1
        if let reported = response.value(forHTTPHeaderField: "Content-Length") {
            guard Int64(reported) == count else { throw MediaProblem.invalidRange }
        }
        return MediaResponse(length: total, bytes: count, mime: response.mimeType,
                             revision: StrongETag(response.value(forHTTPHeaderField: "ETag")))
    }
}

struct MediaResponse {
    let length: Int64
    let bytes: Int64
    let mime: String?
    let revision: StrongETag?
}

extension Entry {
    var mediaKind: MediaKind? {
        guard !folder else { return nil }
        switch (name as NSString).pathExtension.lowercased() {
        case "mp4", "m4v", "mov": return .video
        case "m4a", "mp3", "aac", "wav", "aiff", "aif", "caf": return .audio
        default: return nil
        }
    }

    var looksLikeMedia: Bool {
        !folder && (mediaKind != nil || mime.hasPrefix("video/") || mime.hasPrefix("audio/"))
    }
}

enum MediaKind: Equatable { case video, audio }
