import XCTest
@testable import Cloudora

final class SMBShareTests: XCTestCase {
    func testAddressSeparatesServerShareAndFolder() throws {
        let share = try SMBShare("smb://nas.example.org:1445/Projekty/Album%20A/")
        XCTAssertEqual(share.server.absoluteString, "smb://nas.example.org:1445")
        XCTAssertEqual(share.name, "Projekty")
        XCTAssertEqual(share.folder, "Album A")
    }

    func testAddressRejectsCredentialsAndTraversal() {
        for address in ["https://nas.example.org/share", "smb://nas.example.org", "smb://nas.example.org:0/share",
                        "smb://user:pass@nas.example.org/share", "smb://nas.example.org/share?key=1",
                        "smb://nas.example.org/share/%2e%2e", "smb://nas.example.org/share/one%2ftwo",
                        "smb://nas.example.org/share/one%5ctwo", "smb://nas.example.org/share/file%3Astream"] {
            XCTAssertThrowsError(try SMBShare(address), address)
        }
    }

    func testAuthenticatedEncryptedSambaShare() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["CLOUDORA_SMB_TEST_URL"],
              let login = environment["CLOUDORA_SMB_TEST_USER"],
              let password = environment["CLOUDORA_SMB_TEST_PASSWORD"] else {
            throw XCTSkip("Requires the disposable Samba share")
        }
        guard let url = URL(string: address) else { throw CloudError.address }
        let storage = SMBStorage(account: Account(server: url, login: login, password: password,
                                                 uid: login, kind: .smb))
        let rows = try await storage.children(at: "")
        XCTAssertEqual(rows.map(\.name), ["smb-test.txt"])
        let rejected = SMBStorage(account: Account(server: url, login: login, password: password + "-invalid",
                                                  uid: login, kind: .smb))
        do {
            _ = try await rejected.children(at: "")
            XCTFail("Samba accepted incorrect credentials")
        } catch SMBShare.SMBError.connect {}

        let folder = "/Cloudora test " + UUID().uuidString
        let source = folder + "/żółć.txt"
        let copy = folder + "/second.txt"
        let moved = folder + "/renamed.txt"
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let received = local.appendingPathExtension("download")
        defer {
            try? FileManager.default.removeItem(at: local)
            try? FileManager.default.removeItem(at: received)
        }
        let data = Data("Encrypted SMB3 test".utf8)
        try data.write(to: local)
        try await storage.perform(.createFolder(folder))
        try await storage.upload(local, to: source, wifiOnly: false, meter: nil)
        do {
            try await storage.upload(local, to: source, wifiOnly: false, meter: nil)
            XCTFail("A transfer must not overwrite an existing destination")
        } catch {}
        try await storage.perform(.copy(source, to: copy))
        try await storage.perform(.move(copy, to: moved))
        try await storage.download(moved, to: received, meter: nil)
        XCTAssertEqual(try Data(contentsOf: received), data)
        let contents = try await storage.children(at: folder)
        XCTAssertEqual(Set(contents.map(\.path)), Set([source, moved]))
        try await storage.perform(.delete(folder, folder: true))
        let final = try await storage.children(at: "")
        XCTAssertEqual(final.map(\.name), ["smb-test.txt"])
    }
}
