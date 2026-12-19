import Foundation

struct PlaybackBookmark: Codable, Identifiable {
    let path: String
    let mime: String
    let revision: String
    let seconds: Double
    let updated: Date
    let completed: Bool

    var id: String { path }
    var entry: Entry {
        Entry(path: path, folder: false, size: 0, mime: mime, modified: nil, favorite: false, etag: revision)
    }

    var resumable: Bool { !completed && seconds.isFinite && seconds >= 3 }

    func position(for file: Entry) -> Double {
        guard resumable, path == file.path,
              revision.isEmpty || file.etag.isEmpty || revision == file.etag else { return 0 }
        return seconds
    }
}
