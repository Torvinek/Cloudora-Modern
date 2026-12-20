import Foundation

struct SFTPEndpoint {
    let url: URL
    private let expectedHostKey: Data

    var port: Int { url.port ?? 22 }

    init(address: String, hostKeyFingerprint: String) throws {
        guard let parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "sftp", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              (1...65535).contains(parts.port ?? 22), let url = parts.url
        else { throw CloudError.address }

        for segment in parts.percentEncodedPath.split(separator: "/") {
            guard let name = segment.removingPercentEncoding else { throw CloudError.name }
            try Paths.validate(name)
        }
        guard let fingerprint = Self.parseFingerprint(hostKeyFingerprint) else { throw HostKeyError.invalidFingerprint }
        self.url = url
        expectedHostKey = fingerprint
    }

    /// The SSH library supplies the fingerprint of the presented key before user authentication.
    func verifyHostKey(_ fingerprint: String) throws {
        guard Self.parseFingerprint(fingerprint) == expectedHostKey else { throw HostKeyError.unexpectedKey }
    }

    private static func parseFingerprint(_ fingerprint: String) -> Data? {
        let value = fingerprint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.hasPrefix("SHA256:") else { return nil }
        let base64 = String(value.dropFirst("SHA256:".count))
        guard base64.utf8.count == 43,
              let data = Data(base64Encoded: base64 + "="),
              data.count == 32, data.base64EncodedString() == base64 + "="
        else { return nil }
        return data
    }

    enum HostKeyError: Error, Equatable {
        case invalidFingerprint, unexpectedKey
    }
}
