import Foundation

/// Paths are relative to the configured storage root.
protocol StorageProvider {
    var capabilities: StorageCapabilities { get }
    func children(at path: String) async throws -> [Entry]
    func perform(_ mutation: StorageMutation) async throws
    func upload(_ file: URL, to path: String, wifiOnly: Bool, meter: TransferMeter?) async throws
    func download(_ path: String, to file: URL, meter: TransferMeter?) async throws
}

struct StorageCapabilities: OptionSet {
    let rawValue: Int
    static let favorites = Self(rawValue: 1 << 0)
    static let photos = Self(rawValue: 1 << 1)
    static let publicLinks = Self(rawValue: 1 << 2)
}

enum StorageMutation {
    case createFolder(String)
    case delete(String)
    case copy(String, to: String)
    case move(String, to: String)
}

extension Nextcloud: StorageProvider {
    var capabilities: StorageCapabilities { [.favorites, .photos, .publicLinks] }

    func children(at path: String) async throws -> [Entry] {
        try await list(.folder(path))
    }

    func perform(_ mutation: StorageMutation) async throws {
        switch mutation {
        case .createFolder(let path): try await change("MKCOL", path: path)
        case .delete(let path): try await change("DELETE", path: path)
        case .copy(let path, let destination): try await change("COPY", path: path, destination: destination)
        case .move(let path, let destination): try await change("MOVE", path: path, destination: destination)
        }
    }

    func setFavorite(_ value: Bool, at path: String) async throws {
        try await change("PROPPATCH", path: path, star: value)
    }
}
