import Foundation
import Security
import CryptoKit
import UIKit
import ImageIO

enum Vault {
    private static let key: [String:Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "pl.torvin.cloudora.accounts",
        kSecAttrAccount as String: "profiles"
    ]
    static func read() throws -> [Account] {
        try load([Account].self, named: "profiles") ?? []
    }

    static func load<T: Decodable>(_ type: T.Type, named: String) throws -> T? {
        var query = key
        query[kSecAttrAccount as String] = named
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw CloudError.keychain }
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw CloudError.keychain }
    }

    static func save(_ accounts: [Account]) throws {
        try store(accounts.isEmpty ? nil : accounts, named: "profiles")
    }

    static func store<T: Encodable>(_ value: T?, named: String) throws {
        var key = Self.key
        key[kSecAttrAccount as String] = named
        guard let value = value else {
            let code = SecItemDelete(key as CFDictionary)
            guard code == errSecSuccess || code == errSecItemNotFound else { throw CloudError.keychain }
            return
        }
        let fields: [String:Any] = [
            kSecValueData as String: try JSONEncoder().encode(value),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(key as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            let item = key.merging(fields) { _, value in value }
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw CloudError.keychain }
        } else if status != errSecSuccess { throw CloudError.keychain }
    }
}

struct LocalStore: Sendable {
    let owner: UUID
    private var fm: FileManager { FileManager.default }
    private var base: URL {
        fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(owner.uuidString, isDirectory: true)
    }
    private var staging: URL { fm.temporaryDirectory.appendingPathComponent(owner.uuidString, isDirectory: true) }

    private func prepare(_ dir: URL) throws {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
    }

    func stage(_ name: String) throws -> URL {
        try Paths.validate(name)
        let dir = staging.appendingPathComponent(UUID().uuidString)
        try prepare(dir)
        return dir.appendingPathComponent(name)
    }

    func importFile(_ url: URL, name: String) throws -> URL {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let target = try stage(name)
        var problem: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &problem) { source in
            do {
                guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw CloudError.unsupported
                }
                try fm.copyItem(at: source, to: target)
            } catch { copyError = error }
        }
        if let error = problem ?? (copyError as NSError?) { throw error }
        return target
    }

    private func directory(_ entry: Entry) -> URL {
        let hash = SHA256.hash(data: Data(entry.path.utf8)).map { String(format: "%02x", $0) }.joined()
        return base.appendingPathComponent(hash, isDirectory: true)
    }

    func file(_ entry: Entry) -> URL {
        directory(entry).appendingPathComponent("content").appendingPathComponent(entry.name)
    }

    func save(_ tmp: URL, entry: Entry) throws {
        try Paths.validate(entry.name)
        var folder = base
        try prepare(folder)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let dest = file(entry)
        try prepare(dest.deletingLastPathComponent())
        try fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: tmp.path)
        if fm.fileExists(atPath: dest.path) {
            _ = try fm.replaceItemAt(dest, withItemAt: tmp)
        } else { try fm.moveItem(at: tmp, to: dest) }
        try JSONEncoder().encode(entry).write(to: directory(entry).appendingPathComponent("metadata.json"),
            options: [.atomic, .completeFileProtection])
    }

    func record(_ entries: [String]) throws {
        try prepare(base)
        var folder = base
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try JSONEncoder().encode(entries).write(to: base.appendingPathComponent("history.json"), options: [.atomic, .completeFileProtection])
    }

    func mediaHistory() -> [PlaybackBookmark] {
        let file = base.appendingPathComponent("media.json")
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([PlaybackBookmark].self, from: data)) ?? []
    }

    func recordMedia(_ bookmarks: [PlaybackBookmark]) throws {
        try prepare(base)
        var folder = base
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try JSONEncoder().encode(bookmarks).write(to: base.appendingPathComponent("media.json"),
                                                  options: [.atomic, .completeFileProtection])
    }

    func history() -> [String] {
        guard let data = try? Data(contentsOf: base.appendingPathComponent("history.json")) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    func saved() -> [Entry] {
        let folders = (try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("metadata.json")),
                  let item = try? JSONDecoder().decode(Entry.self, from: data),
                  (try? Paths.validate(item.name)) != nil, fm.fileExists(atPath: file(item).path)
            else { return nil }
            return item
        }
    }

    private var transferDirectory: URL { base.appendingPathComponent("transfers", isDirectory: true) }

    private func transferDirectory(_ id: UUID) -> URL {
        transferDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func persist(_ job: Transfer) throws -> Transfer {
        let kind: TransferRecord.Kind
        let folder = transferDirectory(job.id)
        let record = folder.appendingPathComponent("pending.json")
        var saved = job
        var moved: (source: URL, destination: URL)?
        switch job.kind {
        case .upload(let source):
            try Paths.validate(source.lastPathComponent)
            let payload = folder.appendingPathComponent("input", isDirectory: true)
            let target = payload.appendingPathComponent(source.lastPathComponent)
            if source != target {
                try prepare(payload)
                try fm.moveItem(at: source, to: target)
                moved = (source, target)
            }
            kind = .upload(target.lastPathComponent)
            saved = Transfer(id: job.id, kind: .upload(target), path: job.path)
        case .download(let entry): kind = .download(entry)
        case .keep(let entry): kind = .keep(entry)
        default: return job
        }

        do {
            try prepare(folder)
            var noBackup = base
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try noBackup.setResourceValues(values)
            let metadata = TransferRecord(id: job.id, path: job.path, kind: kind, created: Date())
            try JSONEncoder().encode(metadata).write(to: record, options: [.atomic, .completeFileProtection])
        } catch {
            if let moved = moved { try? fm.moveItem(at: moved.destination, to: moved.source) }
            throw error
        }
        if let moved = moved { try? fm.removeItem(at: moved.source.deletingLastPathComponent()) }
        return saved
    }

    func pendingTransfers() -> [Transfer] {
        let folders = (try? fm.contentsOfDirectory(at: transferDirectory, includingPropertiesForKeys: nil)) ?? []
        let records = folders.compactMap { folder -> TransferRecord? in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("pending.json")),
                  let record = try? JSONDecoder().decode(TransferRecord.self, from: data),
                  record.id.uuidString == folder.lastPathComponent else { return nil }
            return record
        }
        return records.sorted { $0.created < $1.created }.compactMap { record in
            let kind: Transfer.Kind
            switch record.kind {
            case .upload(let name):
                guard (try? Paths.validate(name)) != nil else { return nil }
                let input = transferDirectory(record.id).appendingPathComponent("input").appendingPathComponent(name)
                guard fm.fileExists(atPath: input.path) else { return nil }
                kind = .upload(input)
            case .download(let entry): kind = .download(entry)
            case .keep(let entry): kind = .keep(entry)
            }
            return Transfer(id: record.id, kind: kind, path: record.path, status: .held)
        }
    }

    func forgetPending(_ id: UUID) throws {
        let record = transferDirectory(id).appendingPathComponent("pending.json")
        if fm.fileExists(atPath: record.path) { try fm.removeItem(at: record) }
    }

    func removeTransfer(_ id: UUID) {
        try? fm.removeItem(at: transferDirectory(id))
    }

    func remove(_ entry: Entry) throws { try fm.removeItem(at: directory(entry)) }
    func cleanTemp() { try? fm.removeItem(at: staging) }
    func clear() throws {
        cleanTemp()
        if fm.fileExists(atPath: base.path) { try fm.removeItem(at: base) }
    }
}

final class Thumbnails {
    static let shared = Thumbnails()
    private let images = NSCache<NSString, UIImage>()
    private init() {
        images.totalCostLimit = 12 * 1024 * 1024
        images.countLimit = 120
    }
    func clear() { images.removeAllObjects() }
    func image(_ file: Entry, api: Nextcloud) async throws -> UIImage {
        let key = (api.account.id.uuidString + file.path + "|" + file.etag) as NSString
        if let image = images.object(forKey: key) { return image }
        let data = try await api.thumbnail(file.path)
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 320
              ] as CFDictionary) else { throw CloudError.unsupported }
        let image = UIImage(cgImage: cg)
        images.setObject(image, forKey: key, cost: cg.bytesPerRow * cg.height)
        return image
    }
}
