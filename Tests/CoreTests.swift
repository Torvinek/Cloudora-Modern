import XCTest
@testable import Cloudora

final class CoreTests: XCTestCase {
    private let root = URL(string: "https://cloud.example.org/nc/remote.php/dav/files/user/")!

    func testCredentialsStayOnServer() throws {
        for raw in ["http://cloud.example.org", "https://name:pw@cloud.example.org", "https://test.org?q=1", ""] {
            XCTAssertThrowsError(try Paths.server(raw))
        }
        let api = Nextcloud(account: Account(server: root, login: "login", password: "", uid: "user"))
        XCTAssertThrowsError(try api.request(URL(string:"https://other.example.org")!, "GET"))
        XCTAssertFalse(Paths.sameOrigin(root, URL(string:"https://cloud.example.org:8080/")!))
    }

    func testEncodedPaths() throws {
        let path = "/żółć/100% + #?.txt"
        let url = try Paths.file(root, path)
        XCTAssertEqual(try Paths.relative(url.absoluteString, root: root), path)
        XCTAssertThrowsError(try Paths.file(root, "/../foo"))
        XCTAssertThrowsError(try Paths.relative(root.absoluteString + "x%2Fy", root: root))
        XCTAssertThrowsError(try Paths.relative("/nc/remote.php/dav/files/user2/x", root: root))
        XCTAssertEqual(String(decoding: Paths.form(["token":"+&= %"]), as: UTF8.self), "token=%2B%26%3D%20%25")
    }

    func testMultistatus() throws {
        let xml = """
        <d:multistatus xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns">
        <d:response><d:href>\(root.path)/Album%201/</d:href>
        <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype><oc:favorite>1</oc:favorite>
        <d:creationdate>2025-01-02T03:04:05Z</d:creationdate>
        <oc:fileid>42</oc:fileid><oc:checksums><oc:checksum>SHA1:abc</oc:checksum><oc:checksum>MD5:def</oc:checksum></oc:checksums>
        </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
        <d:propstat><d:prop><oc:favorite/></d:prop><d:status>HTTP/1.1 404 Not Found</d:status></d:propstat>
        </d:response></d:multistatus>
        """
        let data = Data(xml.utf8)
        let rows = try MultiStatus(root: root).read(data)
        XCTAssertEqual(rows.map(\.path), ["/Album 1"])
        XCTAssertTrue(try XCTUnwrap(rows.first).favorite)
        XCTAssertTrue(try XCTUnwrap(rows.first).folder)
        XCTAssertEqual(rows.first?.details?.fileID, "42")
        XCTAssertEqual(rows.first?.details?.checksums, ["SHA1:abc", "MD5:def"])
        XCTAssertNotNil(rows.first?.details?.created)
        XCTAssertNil(rows.first?.details?.owner)
        XCTAssertThrowsError(try MultiStatus(root: root, writing: true).read(data))
        XCTAssertThrowsError(try MultiStatus(root: root).read(Data("<html/>".utf8)))
    }

    func testPollRecoversAfterNetworkLossAndPendingGrant() async throws {
        let flow = LoginFlow(login: root, poll: .init(token: "test", endpoint: root))
        var attempts = 0
        let result = try await flow.wait(for: root, pollRequest: { _, fields in
            XCTAssertEqual(fields["token"], "test")
            attempts += 1
            if attempts == 1 { throw URLError(.networkConnectionLost) }
            if attempts == 2 { throw CloudError.http(404) }
            return try JSONEncoder().encode(LoginFlow.Result(server: self.root.absoluteString, loginName: "u", appPassword: "test"))
        }, pause: { _ in })
        XCTAssertEqual(result.loginName, "u")
        XCTAssertEqual(attempts, 3)
    }

    func testSearchAndNames() throws {
        XCTAssertTrue(DAV.photos("a&b", limit: 50).contains("/files/a&amp;b"))
        for name in ["..", ".", "  ", "a/b", "a\\b", "\n"] { XCTAssertThrowsError(try Paths.validate(name)) }
    }
}
