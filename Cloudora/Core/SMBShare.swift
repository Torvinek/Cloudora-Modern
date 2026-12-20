import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct SMBShare {
    let server: URL
    let name: String
    let folder: String

    init(_ address: String) throws {
        guard var parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "smb", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              (1...65535).contains(parts.port ?? 445)
        else { throw CloudError.address }

        let segments = try parts.percentEncodedPath.split(separator: "/").map { part in
            guard let name = part.removingPercentEncoding,
                  name.rangeOfCharacter(from: CharacterSet(charactersIn: ":*?\"<>|")) == nil
            else { throw CloudError.name }
            try Paths.validate(name)
            return name
        }
        parts.path = ""
        guard let share = segments.first, let server = parts.url else { throw CloudError.address }
        self.server = server
        name = share
        folder = segments.dropFirst().joined(separator: "/")
    }
}

#if canImport(AMSMB2)
import AMSMB2

extension SMBShare {
    func listRoot(login: String, password: String) async throws -> [String] {
        guard !login.isEmpty, !password.isEmpty else { throw CloudError.permission }
        let credential = URLCredential(user: login, password: password, persistence: .none)
        guard let manager = SMB2Manager(url: server, credential: credential) else { throw CloudError.address }
        manager.timeout = 15
        try Task.checkCancellation()
        let entries: [[URLResourceKey: Any]]
        do {
            try await manager.connectShare(name: name, encrypted: true)
        } catch {
            try? await manager.disconnectShare()
            throw SMBError.connect(error)
        }
        do {
            entries = try await manager.contentsOfDirectory(atPath: folder)
        } catch {
            try? await manager.disconnectShare()
            throw SMBError.list(error)
        }
        try? await manager.disconnectShare()
        try Task.checkCancellation()
        return entries.compactMap { $0[.nameKey] as? String }
    }

    enum SMBError: Error {
        case connect(Error), list(Error)
    }
}
#endif
