import Foundation
import Citadel
import Logging
import NIOCore
import NIOSSH

struct SFTPStorage: StorageProvider {
    let account: Account
    var capabilities: StorageCapabilities { [] }

    func children(at path: String) async throws -> [Entry] {
        let endpoint = try SFTPEndpoint(address: account.server.absoluteString)
        let remote = try endpoint.path(path)
        let parent = path.split(separator: "/").map { "/" + $0 }.joined()
        return try await use(endpoint) { client in
            try await Self.list(client, remote).compactMap { item in
                guard Self.isDirectory(item.attributes) || Self.isFile(item.attributes), (try? Paths.validate(item.filename)) != nil else { return nil }
                return Entry(path: parent + "/" + item.filename, folder: Self.isDirectory(item.attributes),
                             size: Int64(clamping: item.attributes.size ?? 0), mime: StorageFileType.mime(item.filename),
                             modified: item.attributes.accessModificationTime?.modificationTime,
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
                guard try await !Self.exists(client, remote) else { throw CloudError.http(409) }
                try await client.createDirectory(atPath: remote)
            case .delete(let path, _):
                try await Self.remove(client, path: endpoint.path(path, requiresChild: true), depth: 0)
            case .move(let path, let destination, _):
                try await client.rename(at: endpoint.path(path, requiresChild: true),
                                        to: endpoint.path(destination, requiresChild: true))
            case .copy(let path, let destination, let folder):
                let source = try endpoint.path(path, requiresChild: true)
                let target = try endpoint.path(destination, requiresChild: true)
                guard target != source, !folder || !target.hasPrefix(source + "/") else { throw CloudError.name }
                try await Self.publish(client, target: target) { temporary in
                    try await Self.copy(client, source: source, target: temporary, depth: 0)
                }
            }
        }
    }

    func upload(_ file: URL, to path: String, wifiOnly: Bool, meter: TransferMeter?) async throws {
        guard !wifiOnly else { throw RawTransferError.wifiOnly }
        let endpoint = try SFTPEndpoint(address: account.server.absoluteString)
        let remote = try endpoint.path(path, requiresChild: true)
        try await use(endpoint) { client in
            try await Self.publish(client, target: remote) { temporary in
                try await Self.send(client, file: file, path: temporary, meter: meter)
            }
        }
    }

    func download(_ path: String, to file: URL, meter: TransferMeter?) async throws {
        let endpoint = try SFTPEndpoint(address: account.server.absoluteString)
        let remote = try endpoint.path(path, requiresChild: true)
        let temporary = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try await use(endpoint) { client in
            try await Self.receive(client, path: remote, file: temporary, meter: meter)
            try Task.checkCancellation()
            try FileManager.default.moveItem(at: temporary, to: file)
        }
    }

    private func use<T>(_ endpoint: SFTPEndpoint,
                        _ operation: @escaping @Sendable (SFTPClient) async throws -> T) async throws -> T {
        let key = try SFTPHostKey(account.hostKey ?? "")
        guard let host = endpoint.url.host else { throw CloudError.address }
        let trusted = try NIOSSHPublicKey(openSSHPublicKey: key.line)
        let client: SSHClient
        do {
            try Task.checkCancellation()
            client = try await SSHClient.connect(host: host, port: endpoint.port,
                                                 authenticationMethod: .passwordBased(username: account.login, password: account.password),
                                                 hostKeyValidator: .trustedKeys([trusted]), reconnect: .never,
                                                 connectTimeout: .seconds(15))
        } catch {
            try Task.checkCancellation()
            throw SFTPProblem.connection
        }
        let result: Result<T, Error>
        do {
            result = .success(try await withTaskCancellationHandler(operation: {
                try Task.checkCancellation()
                var logger = Logger(label: "pl.torvin.cloudora.sftp")
                logger.logLevel = .critical
                return try await client.withSFTP(logger: logger, operation)
            }, onCancel: { Task { try? await client.close() } }))
        } catch { result = .failure(error) }
        try? await client.close()
        return try result.get()
    }

    private static func list(_ client: SFTPClient, _ path: String) async throws -> [SFTPPathComponent] {
        try await client.listDirectory(atPath: path).flatMap(\.components).filter { (try? Paths.validate($0.filename)) != nil }
    }

    private static func isDirectory(_ attributes: SFTPFileAttributes) -> Bool {
        (attributes.permissions ?? 0) & 0o170000 == 0o040000
    }

    private static func isFile(_ attributes: SFTPFileAttributes) -> Bool {
        (attributes.permissions ?? 0) & 0o170000 == 0o100000
    }

    private static func split(_ path: String) -> (parent: String, name: String) {
        let parent = (path as NSString).deletingLastPathComponent
        return (parent.isEmpty ? "." : parent, (path as NSString).lastPathComponent)
    }

    private static func entry(_ client: SFTPClient, _ path: String) async throws -> SFTPPathComponent? {
        let (parent, name) = split(path)
        return try await list(client, parent).first { $0.filename == name }
    }

    private static func exists(_ client: SFTPClient, _ path: String) async throws -> Bool {
        try await entry(client, path) != nil
    }

    private static func publish(_ client: SFTPClient, target: String,
                                write: (String) async throws -> Void) async throws {
        guard try await !exists(client, target) else { throw CloudError.http(409) }
        let temporary = split(target).parent + "/.cloudora-transfer-" + UUID().uuidString
        do {
            try await write(temporary)
            try Task.checkCancellation()
            try await client.rename(at: temporary, to: target)
        } catch {
            try? await remove(client, path: temporary, depth: 0)
            throw error
        }
    }

    private static func remove(_ client: SFTPClient, path: String, depth: Int) async throws {
        guard depth < 64 else { throw CloudError.unsupported }
        guard let item = try await entry(client, path) else { throw CloudError.http(404) }
        if isDirectory(item.attributes) {
            for child in try await list(client, path) {
                try await remove(client, path: path + "/" + child.filename, depth: depth + 1)
            }
            try await client.rmdir(at: path)
        } else {
            try await client.remove(at: path)
        }
    }

    private static func copy(_ client: SFTPClient, source: String, target: String, depth: Int) async throws {
        guard depth < 64 else { throw CloudError.unsupported }
        try Task.checkCancellation()
        guard let item = try await entry(client, source) else { throw CloudError.http(404) }
        if isDirectory(item.attributes) {
            try await client.createDirectory(atPath: target)
            for child in try await list(client, source) {
                try await copy(client, source: source + "/" + child.filename, target: target + "/" + child.filename,
                               depth: depth + 1)
            }
            return
        }
        guard isFile(item.attributes) else { throw CloudError.unsupported }
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: local) }
        try await receive(client, path: source, file: local, meter: nil)
        try await send(client, file: local, path: target, meter: nil)
    }

    private static func send(_ client: SFTPClient, file: URL, path: String, meter: TransferMeter?) async throws {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        let size = Int64(clamping: try input.seekToEnd())
        try input.seek(toOffset: 0)
        try await client.withFile(filePath: path, flags: [.write, .create, .forceCreate]) { remote in
            var offset: Int64 = 0
            while let data = try input.read(upToCount: 128 * 1024), !data.isEmpty {
                try Task.checkCancellation()
                try await remote.write(ByteBuffer(bytes: data), at: UInt64(offset))
                offset += Int64(data.count)
                meter?.sample(offset, size)
            }
        }
    }

    private static func receive(_ client: SFTPClient, path: String, file: URL, meter: TransferMeter?) async throws {
        guard let item = try await entry(client, path), isFile(item.attributes)
        else { throw CloudError.http(404) }
        guard FileManager.default.createFile(atPath: file.path, contents: nil) else { throw CloudError.permission }
        let output = try FileHandle(forWritingTo: file)
        defer { try? output.close() }
        try await client.withFile(filePath: path, flags: [.read]) { remote in
            var offset: Int64 = 0
            let size = item.attributes.size.map { Int64(clamping: $0) } ?? -1
            while true {
                try Task.checkCancellation()
                let chunk = try await remote.read(from: UInt64(offset), length: 128 * 1024)
                guard chunk.readableBytes > 0 else { break }
                try output.write(contentsOf: Data(chunk.readableBytesView))
                offset += Int64(chunk.readableBytes)
                meter?.sample(offset, size)
            }
            if size >= 0, offset != size { throw CloudError.response }
        }
    }
}
