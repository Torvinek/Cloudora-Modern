import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

class RedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum HTTP {
    static let session = URLSession(configuration: configuration(), delegate: RedirectPolicy(), delegateQueue: nil)

    static func configuration() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.urlCredentialStorage = nil
        c.httpCookieStorage = nil
        c.httpMaximumConnectionsPerHost = 4
        c.timeoutIntervalForRequest = 45
        c.timeoutIntervalForResource = 3600
        return c
    }

    @discardableResult
    static func check(_ response: URLResponse) throws -> Int {
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw CloudError.response }
        guard (200..<300).contains(status) else { throw CloudError.http(status) }
        return status
    }

    static func loginPost(_ url: URL, fields: [String:String] = [:]) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Cloudora Modern iOS", forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Paths.form(fields)
        let (data, response) = try await session.data(for: request)
        try check(response)
        return data
    }
}

struct LoginFlow: Codable {
    struct Poll: Codable { let token: String; let endpoint: URL }
    struct Result: Codable { let server: String; let loginName: String; let appPassword: String }
    let login: URL
    let poll: Poll

    static func start(_ server: URL) async throws -> LoginFlow {
        let data = try await HTTP.loginPost(server.appendingPathComponent("index.php/login/v2"))
        let flow = try JSONDecoder().decode(Self.self, from: data)
        guard Paths.sameOrigin(server, flow.login), Paths.sameOrigin(server, flow.poll.endpoint)
        else { throw CloudError.address }
        return flow
    }

    func wait(for server: URL, until deadline: Date = Date().addingTimeInterval(1200),
              pollRequest: (URL, [String: String]) async throws -> Data = HTTP.loginPost,
              pause: (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) }) async throws -> Result {
        var delay: UInt64 = 2
        while Date() < deadline {
            try Task.checkCancellation()
            do {
                let data = try await pollRequest(poll.endpoint, ["token": poll.token])
                let result = try JSONDecoder().decode(Result.self, from: data)
                guard Paths.sameOrigin(server, try Paths.server(result.server)) else { throw CloudError.address }
                return result
            } catch CloudError.http(404) {
                delay = 2
            } catch let error as URLError where [.networkConnectionLost, .notConnectedToInternet, .timedOut,
                .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed].contains(error.code) {
                delay = min(delay * 2, 12)
            }
            try await pause(delay * 1_000_000_000)
        }
        throw CloudError.timeout
    }

}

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

private struct OCS<T: Decodable>: Decodable {
    struct Body: Decodable {
        struct Meta: Decodable { let statuscode: Int }
        let meta: Meta
        let data: T
    }
    let ocs: Body
}

struct Nextcloud {
    let account: Account
    var dav: URL { account.server.appendingPathComponent("remote.php/dav", isDirectory: true) }
    var root: URL { dav.appendingPathComponent("files").appendingPathComponent(account.uid, isDirectory: true) }

    func request(_ url: URL, _ method: String) throws -> URLRequest {
        guard Paths.sameOrigin(account.server, url) else { throw CloudError.address }
        var r = URLRequest(url: url)
        r.httpMethod = method
        let token = Data((account.login + ":" + account.password).utf8).base64EncodedString()
        r.setValue("Basic " + token, forHTTPHeaderField: "Authorization")
        return r
    }

    func ocs<T: Decodable>(_ path: String, fields: [String:String]? = nil) async throws -> T {
        let target = account.server.appendingPathComponent("ocs/v2.php/" + path)
        guard let url = URL(string: target.absoluteString + "?format=json") else { throw CloudError.address }
        var r = try request(url, fields == nil ? "GET" : "POST")
        r.setValue("true", forHTTPHeaderField: "OCS-APIRequest")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let fields = fields {
            r.httpBody = Paths.form(fields)
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await HTTP.session.data(for: r)
        try HTTP.check(response)
        let body = try JSONDecoder().decode(OCS<T>.self, from: data).ocs
        guard [100, 200].contains(body.meta.statuscode) else { throw CloudError.http(body.meta.statuscode) }
        return body.data
    }

    func serverVersion() async throws -> String {
        struct Capabilities: Decodable {
            struct Version: Decodable { let string: String }
            let version: Version
        }
        let capabilities: Capabilities = try await ocs("cloud/capabilities")
        return capabilities.version.string
    }

    func profile() async throws -> Profile { try await ocs("cloud/user") }

    func share(_ path: String) async throws -> URL {
        struct Share: Decodable { let url: URL }
        let item: Share = try await ocs("apps/files_sharing/api/v1/shares",
            fields: ["path": path, "shareType": "3", "permissions": "1"])
        guard item.url.scheme == "https", item.url.user == nil, item.url.password == nil else { throw CloudError.address }
        return item.url
    }

    enum Listing { case folder(String), photos(Int), favorites }

    func list(_ listing: Listing) async throws -> [Entry] {
        let xml: String
        var r: URLRequest
        var skip = ""
        switch listing {
        case .folder(let path):
            skip = path
            r = try request(Paths.file(root, path).appendingPathComponent("", isDirectory: true), "PROPFIND")
            r.setValue("1", forHTTPHeaderField: "Depth")
            xml = DAV.list
        case .favorites:
            r = try request(root, "REPORT")
            xml = DAV.stars
        case .photos(let limit):
            r = try request(dav, "SEARCH")
            xml = DAV.photos(account.uid, limit: limit)
        }
        r.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(xml.utf8)
        let (tmp, response) = try await HTTP.session.download(for: r)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try HTTP.check(response)
        let data = try Data(contentsOf: tmp, options: .mappedIfSafe)
        return try MultiStatus(root: root).read(data).filter { $0.path != skip }
    }

    func change(_ method: String, path: String, destination: String? = nil, star: Bool? = nil) async throws {
        guard !path.isEmpty else { throw CloudError.name }
        var r = try request(Paths.file(root, path), method)
        if let destination = destination {
            r.setValue(try Paths.file(root, destination).absoluteString, forHTTPHeaderField: "Destination")
            r.setValue("F", forHTTPHeaderField: "Overwrite")
        }
        if let star = star {
            r.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
            r.httpBody = Data(DAV.star(star).utf8)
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

        // Some Nextcloud storage backends keep their validator for writes in the same second.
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

    func thumbnail(_ path: String) async throws -> Data {
        let target = account.server.appendingPathComponent("index.php/core/preview.png")
        var parts = URLComponents(url: target, resolvingAgainstBaseURL: false)
        parts?.percentEncodedQuery = String(decoding: Paths.form(["file":path, "x":"320", "y":"320", "a":"1"]), as: UTF8.self)
        guard let url = parts?.url else { throw CloudError.address }
        let (tmp, response) = try await HTTP.session.download(for: request(url, "GET"))
        defer { try? FileManager.default.removeItem(at: tmp) }
        try HTTP.check(response)
        let size = try tmp.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 2 * 1024 * 1024 else { throw CloudError.unsupported }
        let data = try Data(contentsOf: tmp)
        try HTTP.check(response)
        return data
    }
}
