import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

#if !canImport(FoundationNetworking)
private final class TextDownloadLimit: RedirectPolicy, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var exceeded = false

    var didExceed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return exceeded
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let limit = Int64(TextDocument.maxBytes)
        guard totalBytesWritten > limit || totalBytesExpectedToWrite > limit else { return }
        lock.lock()
        exceeded = true
        lock.unlock()
        downloadTask.cancel()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
#endif

struct WebDAV: StorageProvider {
    let account: Account
    let root: URL
    let capabilities: StorageCapabilities
    private let listingBody: String

    init(account: Account, root: URL? = nil, capabilities: StorageCapabilities = [],
         listingBody: String = DAV.basicList) {
        self.account = account
        self.root = Self.collectionURL(root ?? account.server)
        self.capabilities = capabilities.union(.httpResources)
        self.listingBody = listingBody
    }

    private static func collectionURL(_ url: URL) -> URL {
        let address = url.absoluteString
        guard !address.hasSuffix("/"), let directory = URL(string: address + "/") else { return url }
        return directory
    }

    func request(_ url: URL, _ method: String) throws -> URLRequest {
        guard Paths.sameOrigin(account.server, url) else { throw CloudError.address }
        var r = URLRequest(url: url)
        r.httpMethod = method
        let token = Data((account.login + ":" + account.password).utf8).base64EncodedString()
        r.setValue("Basic " + token, forHTTPHeaderField: "Authorization")
        return r
    }

    func validateRoot() async throws {
        var request = try request(root, "PROPFIND")
        request.setValue("0", forHTTPHeaderField: "Depth")
        let rows = try await readListing(request, xml: DAV.collection, includeRoot: true)
        guard rows.contains(where: { $0.path.isEmpty && $0.folder }) else { throw CloudError.response }
    }

    func children(at path: String) async throws -> [Entry] {
        let folder = try Self.collectionURL(Paths.file(root, path))
        var request = try request(folder, "PROPFIND")
        request.setValue("1", forHTTPHeaderField: "Depth")
        let parent = try Paths.relative(folder.absoluteString, root: root)
        return try await readListing(request, xml: listingBody).filter { $0.parent == parent }
    }

    func readListing(_ request: URLRequest, xml: String, includeRoot: Bool = false) async throws -> [Entry] {
        var r = request
        r.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(xml.utf8)
        let (tmp, response) = try await HTTP.session.download(for: r)
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard try HTTP.check(response) == 207 else { throw CloudError.response }
        let data = try Data(contentsOf: tmp, options: .mappedIfSafe)
        return try MultiStatus(root: root, includeRoot: includeRoot).read(data)
    }

    func perform(_ mutation: StorageMutation) async throws {
        switch mutation {
        case .createFolder(let path): try await change("MKCOL", path: path, folder: true)
        case .delete(let path, let folder): try await change("DELETE", path: path, folder: folder)
        case .copy(let path, let destination, let folder):
            try await change("COPY", path: path, destination: destination, folder: folder)
        case .move(let path, let destination, let folder):
            try await change("MOVE", path: path, destination: destination, folder: folder)
        }
    }

    func change(_ method: String, path: String, destination: String? = nil,
                folder: Bool = false, xml: String? = nil) async throws {
        func target(_ path: String) throws -> URL {
            guard path.contains(where: { $0 != "/" }) else { throw CloudError.name }
            let url = try Paths.file(root, path)
            return folder ? Self.collectionURL(url) : url
        }
        var r = try request(target(path), method)
        if let destination = destination {
            r.setValue(try target(destination).absoluteString, forHTTPHeaderField: "Destination")
            r.setValue("F", forHTTPHeaderField: "Overwrite")
        }
        if let xml = xml {
            r.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
            r.httpBody = Data(xml.utf8)
        }
        let (data, response) = try await HTTP.session.data(for: r)
        if try HTTP.check(response) == 207 { _ = try MultiStatus(root: root, writing: true).read(data) }
    }

    func upload(_ file: URL, to path: String, wifiOnly: Bool = false, meter: TransferMeter? = nil) async throws {
        var r = try request(Paths.file(root, path), "PUT")
        r.allowsCellularAccess = !wifiOnly
        r.setValue("*", forHTTPHeaderField: "If-None-Match")
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (_, response) = try await HTTP.session.upload(for: r, fromFile: file, delegate: meter)
        try HTTP.check(response)
    }

    func mediaRequest(for path: String) throws -> URLRequest { try request(Paths.file(root, path), "GET") }

    func download(_ path: String, to file: URL, meter: TransferMeter? = nil) async throws {
        try await download(request(Paths.file(root, path), "GET"), to: file, meter: meter)
    }

    func download(_ r: URLRequest, to file: URL, meter: TransferMeter?) async throws {
        let (tmp, response) = try await HTTP.session.download(for: r, delegate: meter)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try HTTP.check(response)
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: tmp, to: file)
    }

    func openText(at path: String) async throws -> TextDocument {
        var request = try request(Paths.file(root, path), "GET")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        #if canImport(FoundationNetworking)
        let (tmp, response) = try await HTTP.session.download(for: request)
        #else
        let limit = TextDownloadLimit()
        let (tmp, response): (URL, URLResponse)
        do { (tmp, response) = try await HTTP.session.download(for: request, delegate: limit) }
        catch { if limit.didExceed { throw TextProblem.size }; throw error }
        #endif
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard try HTTP.check(response) == 200 else { throw CloudError.response }
        let revision = StrongETag((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag"))
        return try TextDocument(file: tmp, revision: revision)
    }

    func saveText(_ content: Data, at path: String, matching original: TextDocument,
                  wifiOnly: Bool) async throws -> StrongETag? {
        guard content.count <= TextDocument.maxBytes else { throw TextProblem.size }
        guard let revision = original.revision else { throw TextProblem.readOnly }

        // Some WebDAV servers keep their validator for writes in the same second.
        let current: TextDocument
        do { current = try await openText(at: path) }
        catch is TextProblem { throw TextProblem.conflict }
        catch CloudError.http(404) { throw TextProblem.conflict }
        guard current.revision == revision, current.hasBOM == original.hasBOM,
              current.text.utf8.elementsEqual(original.text.utf8) else { throw TextProblem.conflict }
        try Task.checkCancellation()

        var r = try request(Paths.file(root, path), "PUT")
        r.allowsCellularAccess = !wifiOnly
        r.setValue(revision.value, forHTTPHeaderField: "If-Match")
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (_, response) = try await HTTP.session.upload(for: r, from: content)
        do { try HTTP.check(response) }
        catch CloudError.http(412) { throw TextProblem.conflict }
        return StrongETag((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag"))
    }

}
