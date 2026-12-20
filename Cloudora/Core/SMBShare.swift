import Foundation
import AMSMB2
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct SMBShare {
    let server: URL
    let name: String
    let folder: String

    init(_ address: String) throws {
        guard var parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "smb", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              (1...65535).contains(parts.port ?? 445)
        else { throw CloudError.address }

        let segments = try parts.percentEncodedPath.split(separator: "/").map { part in
            guard let name = part.removingPercentEncoding else { throw CloudError.name }
            try Self.validate(name)
            return name
        }
        parts.path = ""
        guard let share = segments.first, let server = parts.url else { throw CloudError.address }
        self.server = server
        name = share
        folder = segments.dropFirst().joined(separator: "/")
    }

    private static func validate(_ name: String) throws {
        try Paths.validate(name)
        guard name.rangeOfCharacter(from: CharacterSet(charactersIn: ":*?\"<>|")) == nil,
              !name.hasSuffix("."), !name.hasSuffix(" ") else { throw CloudError.name }
    }

    func path(_ relative: String, requiresChild: Bool = false) throws -> String {
        let parts = relative.split(separator: "/").map(String.init)
        guard !requiresChild || !parts.isEmpty else { throw CloudError.name }
        for part in parts { try Self.validate(part) }
        return ([folder] + parts).filter { !$0.isEmpty }.joined(separator: "/")
    }

    func withConnection<T>(login: String, password: String,
                           _ operation: (SMB2Manager) async throws -> T) async throws -> T {
        guard !login.isEmpty, !password.isEmpty else { throw CloudError.permission }
        let credential = URLCredential(user: login, password: password, persistence: .none)
        guard let manager = SMB2Manager(url: server, credential: credential) else { throw CloudError.address }
        manager.timeout = 15
        try Task.checkCancellation()
        do { try await manager.connectShare(name: name, encrypted: true) }
        catch {
            try? await manager.disconnectShare()
            throw SMBError.connect(error)
        }
        let result: Result<T, Error>
        do {
            try Task.checkCancellation()
            result = .success(try await operation(manager))
        } catch { result = .failure(error) }
        try? await manager.disconnectShare()
        return try result.get()
    }

    enum SMBError: Error, LocalizedError {
        case connect(Error)

        var errorDescription: String? { tr("smbConnectionFailed") }
    }
}

struct SMBStorage: StorageProvider {
    let account: Account
    var capabilities: StorageCapabilities { [] }

    func children(at path: String) async throws -> [Entry] {
        let share = try SMBShare(account.server.absoluteString)
        let remote = try share.path(path)
        let parent = path.split(separator: "/").map { "/" + $0 }.joined()
        return try await use(share) { client in
            try await client.contentsOfDirectory(atPath: remote).compactMap { item in
                guard let name = item[.nameKey] as? String,
                      let _ = try? share.path(name, requiresChild: true),
                      !name.contains("/")
                else { return nil }
                let folder = item[.fileResourceTypeKey] as? URLFileResourceType == .directory
                return Entry(path: parent + "/" + name, folder: folder,
                             size: item[.fileSizeKey] as? Int64 ?? 0,
                             mime: StorageFileType.mime(name),
                             modified: item[.contentModificationDateKey] as? Date,
                             favorite: false, etag: "")
            }
        }
    }

    func perform(_ mutation: StorageMutation) async throws {
        let share = try SMBShare(account.server.absoluteString)
        try await use(share) { client in
            switch mutation {
            case .createFolder(let path):
                try await client.createDirectory(atPath: share.path(path, requiresChild: true))
            case .delete(let path, let folder):
                try await Self.remove(client, path: share.path(path, requiresChild: true), folder: folder)
            case .move(let path, let destination, _):
                try await client.moveItem(atPath: share.path(path, requiresChild: true),
                                          toPath: share.path(destination, requiresChild: true))
            case .copy(let path, let destination, let folder):
                let source = try share.path(path, requiresChild: true)
                let target = try share.path(destination, requiresChild: true)
                let lowerSource = source.lowercased()
                let lowerTarget = target.lowercased()
                guard lowerTarget != lowerSource, !folder || !lowerTarget.hasPrefix(lowerSource + "/")
                else { throw CloudError.name }
                try await Self.publish(client, target: target, folder: folder) { temporary in
                    try await client.copyItem(atPath: source, toPath: temporary, recursive: folder, progress: nil)
                }
            }
        }
    }

    func upload(_ file: URL, to path: String, wifiOnly: Bool, meter: TransferMeter?) async throws {
        guard !wifiOnly else { throw RawTransferError.wifiOnly }
        let share = try SMBShare(account.server.absoluteString)
        let remote = try share.path(path, requiresChild: true)
        let size = Int64(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        let signal = TransferSignal()
        try await signal.run {
            try await use(share) { client in
                try await Self.publish(client, target: remote, folder: false) { temporary in
                    try await client.uploadItem(at: file, toPath: temporary) { written in
                        meter?.sample(written, size)
                        return !signal.isCancelled
                    }
                }
            }
        }
    }

    func download(_ path: String, to file: URL, meter: TransferMeter?) async throws {
        let share = try SMBShare(account.server.absoluteString)
        let remote = try share.path(path, requiresChild: true)
        let temporary = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let signal = TransferSignal()
        try await signal.run {
            try await use(share) { client in
                try await client.downloadItem(atPath: remote, to: temporary) { received, total in
                    meter?.sample(received, total)
                    return !signal.isCancelled
                }
                try Task.checkCancellation()
                try FileManager.default.moveItem(at: temporary, to: file)
            }
        }
    }

    private static let pendingPrefix = ".cloudora-transfer-"

    private func use<T>(_ share: SMBShare, _ operation: (SMB2Manager) async throws -> T) async throws -> T {
        do { return try await share.withConnection(login: account.login, password: account.password, operation) }
        catch POSIXError.EACCES { throw CloudError.permission }
        catch POSIXError.EPERM { throw CloudError.permission }
        catch POSIXError.ENOENT { throw CloudError.http(404) }
        catch POSIXError.EEXIST { throw CloudError.http(409) }
        catch POSIXError.ENOSPC { throw CloudError.http(507) }
    }

    private static func remove(_ client: SMB2Manager, path: String, folder: Bool) async throws {
        if folder { try await client.removeDirectory(atPath: path, recursive: true) }
        else { try await client.removeFile(atPath: path) }
    }

    private static func publish(_ client: SMB2Manager, target: String, folder: Bool,
                                write: (String) async throws -> Void) async throws {
        let directories = target.split(separator: "/").dropLast()
        let temporary = (directories.map(String.init) + [pendingPrefix + UUID().uuidString]).joined(separator: "/")
        do {
            try await write(temporary)
            try Task.checkCancellation()
            try await client.moveItem(atPath: temporary, toPath: target)
        } catch {
            try? await remove(client, path: temporary, folder: folder)
            throw error
        }
    }
}
