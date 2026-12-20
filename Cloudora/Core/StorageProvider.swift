import Foundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif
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

extension StorageProvider {
    func mediaRequest(for path: String) throws -> URLRequest { throw CloudError.unsupported }
    func openText(at path: String) async throws -> TextDocument { throw CloudError.unsupported }
    func saveText(_ content: Data, at path: String, matching original: TextDocument,
                  wifiOnly: Bool) async throws -> StrongETag? { throw CloudError.unsupported }
}

enum StorageFileType {
    static func mime(_ name: String) -> String {
        #if canImport(UniformTypeIdentifiers)
        let suffix = (name as NSString).pathExtension
        return UTType(filenameExtension: suffix)?.preferredMIMEType ?? ""
        #else
        return ""
        #endif
    }
}

enum RawTransferError: Error, LocalizedError {
    case wifiOnly

    var errorDescription: String? { tr("rawWiFiOnly") }
}

struct StorageCapabilities: OptionSet {
    let rawValue: Int
    static let favorites = Self(rawValue: 1 << 0)
    static let photos = Self(rawValue: 1 << 1)
    static let publicLinks = Self(rawValue: 1 << 2)
    static let httpResources = Self(rawValue: 1 << 3)
}

enum StorageMutation {
    case createFolder(String)
    case delete(String, folder: Bool = false)
    case copy(String, to: String, folder: Bool = false)
    case move(String, to: String, folder: Bool = false)
}
