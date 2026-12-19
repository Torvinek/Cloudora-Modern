import Foundation
import ZIPFoundation

enum ZipProblem: Error, LocalizedError {
    case unsafePath, duplicate, limit, incomplete, space, partial

    var errorDescription: String? {
        switch self {
        case .unsafePath: return tr("zipUnsafe")
        case .duplicate: return tr("zipDuplicate")
        case .limit: return tr("zipLimit")
        case .incomplete: return tr("zipDamaged")
        case .space: return tr("zipSpace")
        case .partial: return tr("zipPartial")
        }
    }
}

struct ZipMember: Identifiable {
    let path: String
    let folder: Bool
    let size: UInt64
    var id: String { path }
}

/// Validates the whole directory before creating files and checks output size again during decoding.
enum ZipArchive {
    static let maxEntries = 5_000
    static let maxBytes: UInt64 = 2 * 1024 * 1024 * 1024
    static let bufferSize = 64 * 1024

    static func components(of path: String, folder: Bool) throws -> [String] {
        let cleaned = folder && path.hasSuffix("/") ? String(path.dropLast()) : path
        let parts = cleaned.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count <= 32, cleaned.utf8.count <= 1_024 else { throw ZipProblem.limit }
        for part in parts {
            guard (try? Paths.validate(part)) != nil, part.utf8.count <= 255,
                  !part.contains(":") else { throw ZipProblem.unsafePath }
        }
        return parts
    }

    struct Names {
        private struct Node {
            let path: String
            let folder: Bool
            var explicit: Bool
        }
        private var nodes = [String: Node]()

        mutating func insert(_ parts: [String], folder: Bool, checkCancelled: () throws -> Void) throws {
            var path = ""
            for (index, part) in parts.enumerated() {
                try checkCancelled()
                path += (index == 0 ? "" : "/") + part
                let key = path.folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                let leaf = index == parts.count - 1
                let isFolder = !leaf || folder
                if var node = nodes[key] {
                    guard node.path.utf8.elementsEqual(path.utf8), node.folder == isFolder,
                          !(leaf && node.explicit) else { throw ZipProblem.duplicate }
                    if leaf {
                        node.explicit = true
                        nodes[key] = node
                    }
                } else {
                    guard nodes.count < maxEntries else { throw ZipProblem.limit }
                    nodes[key] = Node(path: path, folder: isFolder, explicit: leaf)
                }
            }
        }
    }

    static func inspect(_ url: URL, checkCancelled: () throws -> Void) throws -> [ZipMember] {
        let archive = try open(url)
        return try scan(archive, expected: directoryCount(url), checkCancelled: checkCancelled).map(\.member)
    }

    private static func open(_ url: URL) throws -> Archive {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size >= 0, UInt64(size) <= maxBytes else { throw ZipProblem.limit }
        do { return try Archive(url: url, accessMode: .read) }
        catch { throw ZipProblem.incomplete }
    }

    /// A truncated central directory can terminate the library's iterator early.
    private static func directoryCount(_ url: URL) throws -> Int {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let length = try handle.seekToEnd()
        guard length >= 22 else { throw ZipProblem.incomplete }
        let window = Int(min(length, 65_557))
        try handle.seek(toOffset: length - UInt64(window))
        let bytes = [UInt8](try handle.read(upToCount: window) ?? Data())
        guard bytes.count == window else { throw ZipProblem.incomplete }
        func word(_ index: Int) -> Int { Int(bytes[index]) + (Int(bytes[index + 1]) << 8) }
        for index in stride(from: window - 22, through: 0, by: -1) {
            guard bytes[index] == 80, bytes[index + 1] == 75, bytes[index + 2] == 5,
                  bytes[index + 3] == 6, word(index + 20) == window - index - 22 else { continue }
            let count = word(index + 10)
            guard (1...maxEntries).contains(count) else { throw ZipProblem.limit }
            guard word(index + 4) == 0, word(index + 6) == 0, word(index + 8) == count else {
                throw ZipProblem.incomplete
            }
            return count
        }
        throw ZipProblem.incomplete
    }

    private struct CheckedEntry {
        let member: ZipMember
        let entry: ZIPFoundation.Entry
    }

    private static func scan(_ archive: Archive, expected: Int, checkCancelled: () throws -> Void) throws -> [CheckedEntry] {
        var result = [CheckedEntry]()
        var names = Names()
        var size: UInt64 = 0
        for entry in archive {
            try checkCancelled()
            guard entry.type == .file || entry.type == .directory else { throw ZipProblem.unsafePath }
            let folder = entry.type == .directory
            guard (!folder || entry.uncompressedSize == 0), entry.uncompressedSize <= maxBytes - size,
                  result.count < maxEntries else { throw ZipProblem.limit }
            let parts = try components(of: entry.path, folder: folder)
            try names.insert(parts, folder: folder, checkCancelled: checkCancelled)
            size += entry.uncompressedSize
            result.append(CheckedEntry(member: ZipMember(path: parts.joined(separator: "/"),
                                                        folder: folder, size: entry.uncompressedSize), entry: entry))
        }
        guard result.count == expected else { throw ZipProblem.incomplete }
        return result
    }

    static func extract(_ source: URL, into root: URL, cancellation: Progress,
                        report: (Int, Int) -> Void) throws -> [ZipMember] {
        let checkCancelled = { if cancellation.isCancelled { throw CancellationError() } }
        let archive = try open(source)
        let entries = try scan(archive, expected: directoryCount(source), checkCancelled: checkCancelled)
        let total = entries.reduce(UInt64(0)) { $0 + $1.member.size }
        let free = try root.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        if let free = free, free >= 0, total > UInt64(free) { throw ZipProblem.space }
        for (index, checked) in entries.enumerated() {
            try checkCancelled()
            let member = checked.member
            let url = try Paths.file(root, member.path)
            if member.folder {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            } else {
                try extractFile(checked.entry, from: archive, to: url, checkCancelled: checkCancelled)
            }
            report(index + 1, entries.count)
        }
        return entries.map(\.member)
    }

    private static func extractFile(_ entry: ZIPFoundation.Entry, from archive: Archive, to url: URL,
                                    checkCancelled: () throws -> Void) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard !fm.fileExists(atPath: url.path), fm.createFile(atPath: url.path, contents: nil) else {
            throw ZipProblem.duplicate
        }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        var written: UInt64 = 0
        let crc = try archive.extract(entry, bufferSize: bufferSize) { chunk in
            try checkCancelled()
            guard UInt64(chunk.count) <= entry.uncompressedSize - written else { throw ZipProblem.limit }
            try file.write(contentsOf: chunk)
            written += UInt64(chunk.count)
        }
        guard written == entry.uncompressedSize, crc == entry.checksum else { throw ZipProblem.incomplete }
        try file.synchronize()
    }

}

actor ZipWriter {
    private var archive: Archive?

    init(output: URL) throws { archive = try Archive(url: output, accessMode: .create, pathEncoding: nil) }

    func add(_ source: URL, as path: String, folder: Bool, cancellation: Progress) throws {
        if cancellation.isCancelled { throw CancellationError() }
        guard let archive = archive else { throw ZipProblem.incomplete }
        try archive.addEntry(with: path + (folder ? "/" : ""), fileURL: source,
                             compressionMethod: folder ? .none : .deflate,
                             bufferSize: ZipArchive.bufferSize, progress: cancellation)
    }

    func close() { archive = nil }
}
