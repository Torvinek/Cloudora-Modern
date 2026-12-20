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

struct VersionHistory {
    let currentDate: Date?
    let currentSize: Int64?
    let previous: [FileVersion]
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

    func versions(for fileID: String, path: String) async throws -> VersionHistory {
        let folder = try versionFolder(fileID)
        let props = "<d:getlastmodified/><d:getcontentlength/><nc:version-label/>"
        async let snapshot = currentVersion(at: path, fileID: fileID)
        async let listed = recoveryList(at: folder, properties: props)
        let (current, rows) = try await (snapshot, listed)
        guard let modified = current.modified else { throw CloudError.response }

        // Nextcloud includes the live file in this listing, with no archived content to fetch.
        let previous = rows.compactMap { row -> FileVersion? in
            let timestamp = Int64(row.name).map { Date(timeIntervalSince1970: Double($0)) }
            let date = row.modified ?? timestamp
            guard date != modified else { return nil }
            return FileVersion(id: row.name, date: date, size: row.recovery?.size,
                               label: row.recovery?.versionLabel)
        }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        return VersionHistory(currentDate: modified, currentSize: current.recovery?.size, previous: previous)
    }

    private func currentVersion(at path: String, fileID: String) async throws -> Entry {
        let parts = path.split(separator: "/")
        guard let name = parts.last else { throw CloudError.name }
        let parent = parts.dropLast().joined(separator: "/")
        let parentURL = try Paths.file(root, parent)
        let items = try await recoveryList(at: Paths.file(root, path), properties:
            "<d:getlastmodified/><d:getcontentlength/><oc:fileid/>", depth: "0", relativeTo: parentURL)
        guard let file = items.first(where: { $0.name == name }), file.details?.fileID == fileID else {
            throw CloudError.http(409)
        }
        return file
    }

    func restoreVersion(_ id: String, for fileID: String) async throws {
        try await restore(from: versionFolder(fileID), id: id, below: versionsRoot, destinationName: "target")
    }

    func downloadVersion(_ id: String, for fileID: String, to file: URL) async throws {
        try Paths.validate(id)
        let r = try request(Paths.file(versionFolder(fileID), id), "GET")
        try await files.download(r, to: file, meter: nil)
    }

    private func versionFolder(_ fileID: String) throws -> URL {
        guard !fileID.utf8.isEmpty, fileID.utf8.allSatisfy({ (48...57).contains($0) }) else {
            throw CloudError.name
        }
        return versionsRoot.appendingPathComponent("versions", isDirectory: true)
            .appendingPathComponent(fileID, isDirectory: true)
    }

    private func recoveryList(at url: URL, properties: String, depth: String = "1",
                              relativeTo root: URL? = nil) async throws -> [Entry] {
        var r = try request(url, "PROPFIND")
        r.setValue(depth, forHTTPHeaderField: "Depth")
        r.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data("<d:propfind \(DAV.namespaces) xmlns:nc=\"http://nextcloud.org/ns\"><d:prop>\(properties)</d:prop></d:propfind>".utf8)
        let (tmp, response) = try await HTTP.session.download(for: r)
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard try HTTP.check(response) == 207 else { throw CloudError.response }
        let data = try Data(contentsOf: tmp, options: .mappedIfSafe)
        return try MultiStatus(root: root ?? url, recovery: true).read(data).filter { $0.parent.isEmpty }
    }

    private func restore(from source: URL, id: String, below root: URL, destinationName: String? = nil) async throws {
        try Paths.validate(id)
        let dest = try Paths.file(root.appendingPathComponent("restore", isDirectory: true), destinationName ?? id)
        try await recoveryRequest("MOVE", url: Paths.file(source, id), destination: dest)
    }

    private func recoveryRequest(_ method: String, url: URL, destination: URL? = nil) async throws {
        var r = try request(url, method)
        if let destination = destination {
            // Restore targets are virtual DAV nodes. Nextcloud resolves conflicts after MOVE.
            r.setValue(destination.absoluteString, forHTTPHeaderField: "Destination")
        }
        let (data, response) = try await HTTP.session.data(for: r)
        if try HTTP.check(response) == 207 { _ = try MultiStatus(root: url, writing: true).read(data) }
    }
}
