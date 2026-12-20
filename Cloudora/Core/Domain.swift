import Foundation

func tr(_ key: String) -> String { NSLocalizedString(key, comment: "") }

enum CloudError: Error, LocalizedError {
    case wifi, address, name, response, timeout, keychain, permission, unsupported
    case http(Int)
    var errorDescription: String? {
        switch self {
        case .wifi: return tr("needWifi")
        case .address: return tr("badAddress")
        case .name: return tr("badName")
        case .response: return tr("badResponse")
        case .timeout: return tr("expired")
        case .keychain: return tr("vaultError")
        case .permission: return tr("noAccess")
        case .unsupported: return tr("unsupported")
        case .http(401): return tr("unauthorized")
        case .http(403): return tr("noAccess")
        case .http(404): return tr("missing")
        case .http(409), .http(412): return tr("conflict")
        case .http(507): return tr("noSpace")
        case .http(let code): return "\(tr("httpError")) \(code)"
        }
    }
}

func message(_ error: Error) -> String {
    if let urlError = error as? URLError {
        switch urlError.code {
        case .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .secureConnectionFailed:
            return tr("tlsError")
        default: return tr("connectionError") + " (\(urlError.errorCode))"
        }
    }
    if let media = error as? MediaProblem { return media.errorDescription ?? tr("operationError") }
    if let text = error as? TextProblem { return text.errorDescription ?? tr("operationError") }
    if let network = error as? SMBShare.SMBError { return network.errorDescription ?? tr("operationError") }
    if let network = error as? SFTPProblem { return network.errorDescription ?? tr("operationError") }
    if let network = error as? RawTransferError { return network.errorDescription ?? tr("operationError") }
    if let zip = error as? ZipProblem { return zip.errorDescription ?? tr("operationError") }
    return (error as? CloudError)?.errorDescription ?? tr("operationError")
}

enum ServerKind: String, CaseIterable, Codable {
    case nextcloud, webDAV, smb, sftp

    var title: String {
        switch self {
        case .nextcloud: return "Nextcloud"
        case .webDAV: return "WebDAV"
        case .smb: return "SMB3"
        case .sftp: return "SFTP"
        }
    }

    var prefix: String {
        switch self {
        case .smb: return "smb://"
        case .sftp: return "sftp://"
        default: return "https://"
        }
    }

    func address(_ input: String) throws -> URL {
        if self == .sftp { return try SFTPEndpoint(address: input).url }
        if self == .smb {
            let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
            _ = try SMBShare(input)
            guard let url = URL(string: input) else { throw CloudError.address }
            return url
        }
        return try Paths.server(input)
    }
}

struct Account: Codable, Identifiable {
    var id = UUID()
    let server: URL
    let login: String
    let password: String
    var uid: String
    let hostKey: String?
    private var connectionType: ServerKind?

    // Accounts saved before the server picker were all Nextcloud accounts.
    var kind: ServerKind { connectionType ?? .nextcloud }

    init(server: URL, login: String, password: String, uid: String,
         kind: ServerKind = .nextcloud, hostKey: String? = nil) {
        self.server = server
        self.login = login
        self.password = password
        self.uid = uid
        self.hostKey = hostKey
        self.connectionType = kind
    }

    var label: String { login + " · " + String(server.absoluteString.dropFirst(kind.prefix.count)) }
}

struct Profile: Decodable {
    let id: String
    let quota: Quota?
    struct Quota: Decodable {
        let used: Int64?
        let limit: Int64?
        let isUnlimited: Bool

        private enum CodingKeys: String, CodingKey { case used, quota }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            let rawUsed = try values.decodeIfPresent(Int64.self, forKey: .used)
            used = rawUsed.flatMap { $0 >= 0 ? $0 : nil }
            let quotaText = try? values.decode(String.self, forKey: .quota)
            let bytes = (try? values.decode(Int64.self, forKey: .quota)) ?? quotaText.flatMap(Int64.init)
            limit = bytes.flatMap { $0 >= 0 ? $0 : nil }
            isUnlimited = bytes == -3 || quotaText == "none"
        }

        static func formattedBytes(_ bytes: Int64) -> String {
            // Nextcloud calculates quotas in powers of 1024 and labels the units GB, MB, etc.
            ByteCountFormatter.string(fromByteCount: bytes, countStyle: .binary)
        }
    }
}

struct Entry: Identifiable, Codable, Hashable {
    let path: String
    let folder: Bool
    let size: Int64
    let mime: String
    let modified: Date?
    let favorite: Bool
    let etag: String
    struct Details: Codable, Hashable {
        let created: Date?
        let owner: String?
        let fileID: String?
        let permissions: String?
        let checksums: [String]?
    }
    struct RecoveryProperties: Codable, Hashable {
        let trashName: String?
        let originalLocation: String?
        let deletedAt: Date?
        let versionLabel: String?
        let size: Int64?
    }
    var details: Details? = nil
    var recovery: RecoveryProperties? = nil
    var id: String { path }
    var name: String { path.split(separator: "/").last.map(String.init) ?? "" }
    var parent: String { String(path.dropLast(name.count + 1)) }
    var photo: Bool { mime.hasPrefix("image/") }
    var symbol: String {
        if folder { return "folder.fill" }
        if photo { return "photo.fill" }
        if mime.hasPrefix("video/") { return "film" }
        if mime.hasPrefix("audio/") { return "music.note" }
        if mime == "application/pdf" { return "doc.richtext.fill" }
        return "doc.fill"
    }
}

enum Paths {
    static func validate(_ name: String) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              ![".", ".."].contains(name), !name.contains("/"), !name.contains("\\"),
              name.rangeOfCharacter(from: .controlCharacters) == nil else { throw CloudError.name }
    }

    static func server(_ input: String) throws -> URL {
        var raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while raw.hasSuffix("/") { raw.removeLast() }
        guard let url = URL(string: raw), url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil else { throw CloudError.address }
        for part in url.path.split(separator: "/") { try validate(String(part)) }
        return url
    }

    static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        a.scheme?.lowercased() == "https" && b.scheme?.lowercased() == "https" &&
        a.host?.lowercased() == b.host?.lowercased() && (a.port ?? 443) == (b.port ?? 443)
        && b.user == nil && b.password == nil
    }

    static func file(_ root: URL, _ path: String) throws -> URL {
        try path.split(separator: "/").reduce(root) { url, part in
            try validate(String(part))
            return url.appendingPathComponent(String(part), isDirectory: false)
        }
    }

    static func relative(_ href: String, root: URL) throws -> String {
        guard let url = URL(string: href, relativeTo: root)?.absoluteURL, sameOrigin(root, url),
              let encoded = URLComponents(url: url, resolvingAgainstBaseURL: true)?.percentEncodedPath,
              !encoded.lowercased().contains("%2f"), let decoded = encoded.removingPercentEncoding
        else { throw CloudError.response }
        let base = root.path.split(separator: "/")
        let parts = decoded.split(separator: "/")
        guard parts.starts(with: base) else { throw CloudError.response }
        let tail = parts.dropFirst(base.count)
        for part in tail { try validate(String(part)) }
        return tail.isEmpty ? "" : "/" + tail.joined(separator: "/")
    }

    static func form(_ fields: [String: String]) -> Data {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let body = fields.sorted { $0.key < $1.key }.map {
            $0.key + "=" + ($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.joined(separator: "&")
        return Data(body.utf8)
    }
}
