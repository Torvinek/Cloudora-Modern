import XCTest
@testable import Cloudora

final class SFTPEndpointTests: XCTestCase {
    private let knownKey = "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
    private let anotherKey = "SHA256:AQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"

    func testExpectedHostKeyAndCustomPort() throws {
        let endpoint = try SFTPEndpoint(address: "sftp://nas.example.org:2222/srv/Project%20A",
                                       hostKeyFingerprint: knownKey)
        XCTAssertEqual(endpoint.port, 2222)
        XCTAssertEqual(endpoint.url.path, "/srv/Project A")
        XCTAssertNoThrow(try endpoint.verifyHostKey(knownKey))
        XCTAssertThrowsError(try endpoint.verifyHostKey(anotherKey)) {
            XCTAssertEqual($0 as? SFTPEndpoint.HostKeyError, .unexpectedKey)
        }
    }

    func testRequiresValidPinAndCredentialFreeURL() {
        for address in ["ftp://host.example.org", "sftp://user:pass@host.example.org",
                        "sftp://host.example.org/%2E%2E", "sftp://host.example.org/dir%2Fchild"] {
            XCTAssertThrowsError(try SFTPEndpoint(address: address, hostKeyFingerprint: knownKey))
        }
        for pin in ["", "MD5:abc", "SHA256:abc", knownKey + "="] {
            XCTAssertThrowsError(try SFTPEndpoint(address: "sftp://host.example.org/", hostKeyFingerprint: pin)) {
                XCTAssertEqual($0 as? SFTPEndpoint.HostKeyError, .invalidFingerprint)
            }
        }
    }
}
