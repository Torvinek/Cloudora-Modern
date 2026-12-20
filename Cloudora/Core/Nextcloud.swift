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

    var files: WebDAV {
        WebDAV(account: account, root: root, capabilities: [.favorites, .photos, .publicLinks],
               listingBody: DAV.list)
    }

    func request(_ url: URL, _ method: String) throws -> URLRequest { try files.request(url, method) }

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

    func installationStatus() async throws -> NextcloudStatus {
        var request = URLRequest(url: account.server.appendingPathComponent("status.php"))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        let (data, response) = try await HTTP.session.data(for: request)
        try HTTP.check(response)
        return try JSONDecoder().decode(NextcloudStatus.self, from: data)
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

    enum Listing { case photos(Int), favorites }

    func list(_ listing: Listing) async throws -> [Entry] {
        switch listing {
        case .favorites:
            return try await files.readListing(request(root, "REPORT"), xml: DAV.stars)
        case .photos(let limit):
            return try await files.readListing(request(dav, "SEARCH"), xml: DAV.photos(account.uid, limit: limit))
        }
    }

    func setFavorite(_ value: Bool, at path: String) async throws {
        try await files.change("PROPPATCH", path: path, xml: DAV.star(value))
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
