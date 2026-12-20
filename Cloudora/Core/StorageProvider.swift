import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Paths are relative to the configured storage root.
protocol StorageProvider {
    var capabilities: StorageCapabilities { get }
    func mediaRequest(for path: String) throws -> URLRequest
    func openText(at path: String) async throws -> TextDocument
    func saveText(_ content: Data, at path: String, matching original: TextDocument,
                  wifiOnly: Bool) async throws -> StrongETag?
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
    case delete(String, folder: Bool = false)
    case copy(String, to: String, folder: Bool = false)
    case move(String, to: String, folder: Bool = false)
}
