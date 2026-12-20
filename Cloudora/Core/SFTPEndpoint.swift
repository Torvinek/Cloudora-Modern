import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

struct SFTPEndpoint {
    let url: URL

    var port: Int { url.port ?? 22 }

    init(address: String) throws {
        guard let parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "sftp", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              (1...65535).contains(parts.port ?? 22), let url = parts.url
        else { throw CloudError.address }

        for segment in parts.percentEncodedPath.split(separator: "/") {
            guard let name = segment.removingPercentEncoding else { throw CloudError.name }
            try Paths.validate(name)
        }
        self.url = url
    }

    func path(_ relative: String, requiresChild: Bool = false) throws -> String {
        let segments = relative.split(separator: "/").map(String.init)
        guard !requiresChild || !segments.isEmpty else { throw CloudError.name }
        for part in segments { try Paths.validate(part) }
        let base = url.path.split(separator: "/").map(String.init) + segments
        if url.path.hasPrefix("/") { return "/" + base.joined(separator: "/") }
        return base.isEmpty ? "." : base.joined(separator: "/")
    }
}

struct SFTPHostKey {
    let line: String
    private let bytes: Data

    init(_ input: String) throws {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let fields = trimmed.split(whereSeparator: \.isWhitespace)
        let algorithms = ["ssh-ed25519", "ecdsa-sha2-nistp256", "ecdsa-sha2-nistp384", "ecdsa-sha2-nistp521", "ssh-rsa"]
        guard trimmed.rangeOfCharacter(from: .newlines) == nil,
              fields.count >= 2, algorithms.contains(String(fields[0])),
              fields[1].utf8.count <= 8192,
              let data = Data(base64Encoded: String(fields[1])), !data.isEmpty
        else { throw SFTPProblem.invalidKey }
        line = fields.prefix(2).joined(separator: " ")
        bytes = data
    }

    #if canImport(CryptoKit)
    var fingerprint: String {
        "SHA256:" + Data(SHA256.hash(data: bytes)).base64EncodedString().replacingOccurrences(of: "=", with: "")
    }
    #endif
}

enum SFTPProblem: Error, LocalizedError, Equatable {
    case invalidKey, connection

    var errorDescription: String? { tr(self == .invalidKey ? "sftpInvalidKey" : "sftpConnectionFailed") }
}
