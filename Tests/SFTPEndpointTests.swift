import XCTest
@testable import Cloudora

final class SFTPEndpointTests: XCTestCase {
    func testAddressAndPublicKey() throws {
        let endpoint = try SFTPEndpoint(address: "sftp://nas.example.org:2222/srv/Project%20A")
        XCTAssertEqual(endpoint.port, 2222)
        XCTAssertEqual(try endpoint.path("/other"), "/srv/Project A/other")
        XCTAssertThrowsError(try endpoint.path("/../escape"))
        XCTAssertEqual(try SFTPHostKey("ssh-ed25519 YWJj test").line, "ssh-ed25519 YWJj")
    }

    func testRejectsCredentialsAndInvalidHostKeys() {
        for address in ["ftp://host.example.org", "sftp://user:pass@host.example.org",
                        "sftp://host.example.org/%2E%2E", "sftp://host.example.org/dir%2Fchild"] {
            XCTAssertThrowsError(try SFTPEndpoint(address: address))
        }
        for key in ["", "MD5:abc", "SHA256:abc", "ssh-ed25519 #bad!", "ssh-ed25519 YWJj\nssh-ed25519 YWJj"] {
            XCTAssertThrowsError(try SFTPHostKey(key))
        }
    }

    func testPinnedOpenSSHConnectionAndFileOperations() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["CLOUDORA_SFTP_URL"], let url = URL(string: address),
              let user = env["CLOUDORA_SFTP_USER"], let password = env["CLOUDORA_SFTP_PASSWORD"],
              let hostKey = env["CLOUDORA_SFTP_HOST_KEY"], let badKey = env["CLOUDORA_SFTP_OTHER_HOST_KEY"]
        else { throw XCTSkip("Requires the disposable OpenSSH server") }

        let storage = SFTPStorage(account: Account(server: url, login: user, password: password,
                                                   uid: user, kind: .sftp, hostKey: hostKey))
        let bad = SFTPStorage(account: Account(server: url, login: user, password: password,
                                               uid: user, kind: .sftp, hostKey: badKey))
        let initial = try await storage.children(at: "")
        XCTAssertEqual(initial.map(\.name), ["sftp-test.txt"])
        do {
            _ = try await bad.children(at: "")
            XCTFail("SFTP accepted a different host key")
        } catch SFTPProblem.connection {}

        let folder = "/Cloudora " + UUID().uuidString
        let file = folder + "/żółć.txt"
        let copy = folder + "/copy.txt"
        let moved = folder + "/renamed.txt"
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let received = local.appendingPathExtension("download")
        defer {
            try? FileManager.default.removeItem(at: local)
            try? FileManager.default.removeItem(at: received)
        }
        let data = Data("Pinned SFTP transfer".utf8)
        try data.write(to: local)
        try await storage.perform(.createFolder(folder))
        try await storage.upload(local, to: file, wifiOnly: false, meter: nil)
        do {
            try await storage.upload(local, to: file, wifiOnly: false, meter: nil)
            XCTFail("SFTP overwrote an existing destination")
        } catch CloudError.http(409) {}
        try await storage.perform(.copy(file, to: copy))
        try await storage.perform(.move(copy, to: moved))
        try await storage.download(moved, to: received, meter: nil)
        XCTAssertEqual(try Data(contentsOf: received), data)
        try await storage.perform(.delete(folder, folder: true))
        let final = try await storage.children(at: "")
        XCTAssertEqual(final.map(\.name), ["sftp-test.txt"])
    }
}
