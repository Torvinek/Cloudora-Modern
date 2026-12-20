import Foundation
import SwiftSFTP

struct SFTPStorage: StorageProvider {
    let account: Account
    var capabilities: StorageCapabilities { [] }

    func children(at path: String) async throws -> [Entry] {
        let endpoint = try SFTPEndpoint(address: account.server.absoluteString)
        let remote = try endpoint.path(path)
        let parent = path.split(separator: "/").map { "/" + $0 }.joined()
        return try await use(endpoint) { client in
            try await client.listDirectory(path: remote, recursive: false).compactMap { item in
                guard item.isDirectory || item.isRegularFile, (try? Paths.validate(item.fileName)) != nil else { return nil }
                let modified = item.attributes.modificationTime
                return Entry(path: parent + "/" + item.fileName, folder: item.isDirectory,
                             size: Int64(clamping: item.attributes.fileSize), mime: StorageFileType.mime(item.fileName),
                             modified: modified == 0 ? nil : Date(timeIntervalSince1970: Double(modified)),
                             favorite: false, etag: "")
            }
        }
    }

    func perform(_ mutation: StorageMutation) async throws {
        let endpoint = try SFTPEndpoint(address: account.server.absoluteString)
        try await use(endpoint) { client in
            switch mutation {
            case .createFolder(let path):
                let remote = try endpoint.path(path, requiresChild: true)
                guard try await client.stat(path: remote, followLink: false) == nil else { throw CloudError.http(409) }
                try await client.createDirectory(path: remote, makePath: false, mode: .serverDefault)
            case .delete(let path, _):
                try await client.delete(path: endpoint.path(path, requiresChild: true))
            case .move(let path, let destination, _):
                try await client.renameNonPosix(from: endpoint.path(path, requiresChild: true),
                                                to: endpoint.path(destination, requiresChild: true), options: [])
            case .copy(let path, let destination, let folder):
                let source = try endpoint.path(path, requiresChild: true)
                let target = try endpoint.path(destination, requiresChild: true)
                guard target != source, !folder || !target.hasPrefix(source + "/") else { throw CloudError.name }
                let signal = TransferSignal()
                try await signal.run {
                    try await Self.publish(client, target: target) { temporary in
                        try await Self.copy(client, source: source, target: temporary, signal: signal, depth: 0)
                    }
                }
            }
        }
    }

    func upload(_ file: URL, to path: String, wifiOnly: Bool, meter: TransferMeter?) async throws {
        guard !wifiOnly else { throw RawTransferError.wifiOnly }
        let endpoint = try SFTPEndpoint(address: account.server.absoluteString)
        let remote = try endpoint.path(path, requiresChild: true)
        let signal = TransferSignal()
        try await signal.run {
            try await use(endpoint) { client in
                try await Self.publish(client, target: remote) { temporary in
                    try await client.upload(from: file, to: temporary) { written, total, _, _ in
                        meter?.sample(written, total)
                        return !signal.isCancelled
                    }
                }
            }
        }
    }

    func download(_ path: String, to file: URL, meter: TransferMeter?) async throws {
        let endpoint = try SFTPEndpoint(address: account.server.absoluteString)
        let remote = try endpoint.path(path, requiresChild: true)
        let temporary = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let signal = TransferSignal()
        try await signal.run {
            try await use(endpoint) { client in
                guard try await client.statFile(path: remote, followLink: false) != nil
                else { throw CloudError.http(404) }
                try await client.download(from: remote, to: temporary) { received, total, _, _ in
                    meter?.sample(received, total)
                    return !signal.isCancelled
                }
                try Task.checkCancellation()
                try FileManager.default.moveItem(at: temporary, to: file)
            }
        }
    }

    private func use<T>(_ endpoint: SFTPEndpoint, _ operation: (SFTPClient) async throws -> T) async throws -> T {
        let key = try SFTPHostKey(account.hostKey ?? "")
        guard let host = endpoint.url.host else { throw CloudError.address }
        let client = try SFTPClient(openSocketIn: TCPLocation(hostname: host, port: endpoint.port),
                                    operationsTimeOut: 15,
                                    hostKeyAcceptance: .shortHandAcceptedKeys([key.line]),
                                    authentication: .init(name: account.login, auth: .password(account.password)))
        do {
            try Task.checkCancellation()
            try await client.login(timeOut: 15)
        } catch {
            try? await client.close()
            try Task.checkCancellation()
            throw SFTPProblem.connection
        }
        let result: Result<T, Error>
        do {
            try Task.checkCancellation()
            result = .success(try await operation(client))
        } catch { result = .failure(error) }
        try? await client.close()
        return try result.get()
    }

    private static func publish(_ client: SFTPClient, target: String,
                                write: (String) async throws -> Void) async throws {
        guard try await client.stat(path: target, followLink: false) == nil else { throw CloudError.http(409) }
        let temporary = (target as NSString).deletingLastPathComponent
        let name = ".cloudora-transfer-" + UUID().uuidString
        let staging = temporary.isEmpty ? name : (temporary as NSString).appendingPathComponent(name)
        do {
            try await write(staging)
            try Task.checkCancellation()
            try await client.renameNonPosix(from: staging, to: target, options: [])
        } catch {
            try? await client.delete(path: staging)
            throw error
        }
    }

    private static func copy(_ client: SFTPClient, source: String, target: String,
                             signal: TransferSignal, depth: Int) async throws {
        guard depth < 64 else { throw CloudError.unsupported }
        try Task.checkCancellation()
        guard let item = try await client.stat(path: source, followLink: false) else { throw CloudError.http(404) }
        if item.isDirectory {
            try await client.createDirectory(path: target, makePath: false, mode: .serverDefault)
            for child in try await client.listDirectory(path: source, recursive: false) {
                try Paths.validate(child.fileName)
                try await copy(client, source: source + "/" + child.fileName, target: target + "/" + child.fileName,
                               signal: signal, depth: depth + 1)
            }
            return
        }
        guard item.isRegularFile else { throw CloudError.unsupported }
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: local) }
        try await client.download(from: source, to: local) { _, _, _, _ in !signal.isCancelled }
        try Task.checkCancellation()
        try await client.upload(from: local, to: target) { _, _, _, _ in !signal.isCancelled }
    }
}
