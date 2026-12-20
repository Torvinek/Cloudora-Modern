struct PlaybackQueue {
    private(set) var tracks: [Entry]
    private(set) var index: Int

    init(startingWith file: Entry, in listing: [Entry]) {
        if file.mediaKind == .audio {
            let audio = listing.filter { $0.mediaKind == .audio }
            if let position = audio.firstIndex(where: { $0.path == file.path }) {
                tracks = audio
                tracks[position] = file
                index = position
                return
            }
        }
        tracks = [file]
        index = 0
    }

    var current: Entry { tracks[index] }
    var hasPrevious: Bool { index > 0 }
    var hasNext: Bool { index < tracks.count - 1 }

    mutating func select(_ position: Int) -> Bool {
        guard tracks.indices.contains(position), position != index else { return false }
        index = position
        return true
    }
}
