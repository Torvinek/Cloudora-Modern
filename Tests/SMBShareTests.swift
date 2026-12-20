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
        let share = try SMBShare(address)
        let names = try await share.listRoot(login: login, password: password)
        XCTAssertEqual(names, ["smb-test.txt"])
        do {
            _ = try await share.listRoot(login: login, password: password + "-invalid")
            XCTFail("Samba accepted incorrect credentials")
        } catch SMBShare.SMBError.connect {}
    }
}
