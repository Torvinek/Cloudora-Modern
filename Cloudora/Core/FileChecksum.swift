#if canImport(CryptoKit)
import CryptoKit
import Foundation

enum FileChecksum: String, CaseIterable {
    case md5 = "MD5"
    case sha1 = "SHA-1"
    case sha256 = "SHA-256"
    case sha512 = "SHA-512"

    func digest(of url: URL) throws -> String {
        switch self {
        case .md5: return try Self.digest(url, using: Insecure.MD5())
        case .sha1: return try Self.digest(url, using: Insecure.SHA1())
        case .sha256: return try Self.digest(url, using: SHA256())
        case .sha512: return try Self.digest(url, using: SHA512())
        }
    }

    private static func digest<H: HashFunction>(_ url: URL, using algorithm: H) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = algorithm
        while true {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: 256 * 1024), !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        try Task.checkCancellation()
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func compare(_ calculated: String, with input: String) -> Bool? {
        let expected = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard expected.utf8.count == calculated.utf8.count,
              expected.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { return nil }
        return calculated == expected
    }
}
#endif
