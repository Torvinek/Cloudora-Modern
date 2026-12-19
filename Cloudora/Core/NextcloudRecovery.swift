import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct RecoveryFeatures: Decodable, Equatable {
    let trash: Bool
    let deleteFromTrash: Bool
    let versions: Bool

    init(from decoder: Decoder) throws {
        let files = try decoder.container(keyedBy: CodingKeys.self)
        trash = try files.decodeIfPresent(Bool.self, forKey: .trash) ?? false
        let canDelete = try files.decodeIfPresent(Bool.self, forKey: .deleteFromTrash) == true
        deleteFromTrash = trash && canDelete
        versions = try files.decodeIfPresent(Bool.self, forKey: .versions) ?? false
    }

    private enum CodingKeys: String, CodingKey {
        case trash = "undelete"
        case deleteFromTrash = "delete_from_trash"
        case versions = "versioning"
    }
}

struct TrashItem: Identifiable {
    let id: String
    let name: String
    let originalLocation: String?
    let deletedAt: Date?
    let folder: Bool
}

struct FileVersion: Identifiable {
    let id: String
    let date: Date?
    let size: Int64?
    let label: String?
}

extension Nextcloud {
    private var trashRoot: URL {
        dav.appendingPathComponent("trashbin").appendingPathComponent(account.uid, isDirectory: true)
    }

    private var versionsRoot: URL {
        dav.appendingPathComponent("versions").appendingPathComponent(account.uid, isDirectory: true)
    }

    func recoveryFeatures() async throws -> RecoveryFeatures? {
        struct Capabilities: Decodable {
            struct Apps: Decodable { let files: RecoveryFeatures? }
            let capabilities: Apps
        }
        let response: Capabilities = try await ocs("cloud/capabilities")
        return response.capabilities.files
    }

    func trashItems() async throws -> [TrashItem] {
        let folder = trashRoot.appendingPathComponent("trash", isDirectory: true)
        let props = "<d:resourcetype/><nc:trashbin-filename/><nc:trashbin-original-location/><nc:trashbin-deletion-time/>"
        return try await recoveryList(at: folder, properties: props).map {
            TrashItem(id: $0.name, name: $0.recovery?.trashName ?? $0.name,
                      originalLocation: $0.recovery?.originalLocation, deletedAt: $0.recovery?.deletedAt,
                      folder: $0.folder)
        }.sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
    }

    func restoreTrash(_ id: String) async throws {
        let source = trashRoot.appendingPathComponent("trash", isDirectory: true)
        try await restore(from: source, id: id, below: trashRoot)
    }

    func deleteTrash(_ id: String) async throws {
        try Paths.validate(id)
        let root = trashRoot.appendingPathComponent("trash", isDirectory: true)
        try await recoveryRequest("DELETE", url: Paths.file(root, id))
    }

    func emptyTrash() async throws {
        try await recoveryRequest("DELETE", url: trashRoot.appendingPathComponent("trash"))
    }

    func versions(for fileID: String) async throws -> [FileVersion] {
        let folder = try versionFolder(fileID)
        let props = "<d:getlastmodified/><d:getcontentlength/><nc:version-label/>"
        return try await recoveryList(at: folder, properties: props).map {
            let timestamp = Int64($0.name).map { Date(timeIntervalSince1970: Double($0)) }
            return FileVersion(id: $0.name, date: timestamp ?? $0.modified, size: $0.recovery?.size,
                               label: $0.recovery?.versionLabel)
        }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    func restoreVersion(_ id: String, for fileID: String) async throws {
        try await restore(from: versionFolder(fileID), id: id, below: versionsRoot)
    }

    func downloadVersion(_ id: String, for fileID: String, to file: URL) async throws {
        try Paths.validate(id)
        let r = try request(Paths.file(versionFolder(fileID), id), "GET")
        try await download(r, to: file, meter: nil)
    }

    private func versionFolder(_ fileID: String) throws -> URL {
        guard !fileID.utf8.isEmpty, fileID.utf8.allSatisfy({ (48...57).contains($0) }) else {
            throw CloudError.name
        }
        return versionsRoot.appendingPathComponent("versions", isDirectory: true)
            .appendingPathComponent(fileID, isDirectory: true)
    }

    private func recoveryList(at url: URL, properties: String) async throws -> [Entry] {
        var r = try request(url, "PROPFIND")
        r.setValue("1", forHTTPHeaderField: "Depth")
        r.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data("<d:propfind \(DAV.namespaces) xmlns:nc=\"http://nextcloud.org/ns\"><d:prop>\(properties)</d:prop></d:propfind>".utf8)
        let (tmp, response) = try await HTTP.session.download(for: r)
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard try HTTP.check(response) == 207 else { throw CloudError.response }
        let data = try Data(contentsOf: tmp, options: .mappedIfSafe)
        return try MultiStatus(root: url, recovery: true).read(data).filter { $0.parent.isEmpty }
    }

    private func restore(from source: URL, id: String, below root: URL) async throws {
        try Paths.validate(id)
        let dest = try Paths.file(root.appendingPathComponent("restore", isDirectory: true), id)
        try await recoveryRequest("MOVE", url: Paths.file(source, id), destination: dest)
    }

    private func recoveryRequest(_ method: String, url: URL, destination: URL? = nil) async throws {
        var r = try request(url, method)
        if let destination = destination {
            r.setValue(destination.absoluteString, forHTTPHeaderField: "Destination")
            r.setValue("F", forHTTPHeaderField: "Overwrite")
        }
        let (data, response) = try await HTTP.session.data(for: r)
        if try HTTP.check(response) == 207 { _ = try MultiStatus(root: url, writing: true).read(data) }
    }
}
