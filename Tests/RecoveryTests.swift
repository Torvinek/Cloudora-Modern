import Foundation
import XCTest
@testable import Cloudora

final class RecoveryTests: XCTestCase {
    func testFlagsOnlyEnableReportedActions() throws {
        func decode(_ text: String) throws -> RecoveryFeatures {
            try JSONDecoder().decode(RecoveryFeatures.self, from: Data(text.utf8))
        }
        let unavailable = try decode("{}")
        XCTAssertFalse(unavailable.trash)
        XCTAssertFalse(unavailable.deleteFromTrash)
        XCTAssertFalse(unavailable.versions)
        let restoreOnly = try decode(#"{"undelete":true,"delete_from_trash":false}"#)
        XCTAssertTrue(restoreOnly.trash)
        XCTAssertFalse(restoreOnly.deleteFromTrash)
        let enabled = try decode(#"{"undelete":true,"delete_from_trash":true,"versioning":true}"#)
        XCTAssertTrue(enabled.deleteFromTrash)
        XCTAssertTrue(enabled.versions)
    }

    func testRecoveryMetadataAndEncodedName() throws {
        let root = try XCTUnwrap(URL(string: "https://example.org/nc/remote.php/dav/trashbin/user/trash/"))
        let response = """
        <d:multistatus xmlns:d="DAV:" xmlns:nc="http://nextcloud.org/ns">
          <d:response><d:href>\(root.path)/100%25%20%2B.txt.d123</d:href>
            <d:propstat><d:prop>
              <nc:trashbin-filename>100% +.txt</nc:trashbin-filename>
              <nc:trashbin-original-location>folder/100% +.txt</nc:trashbin-original-location>
              <nc:trashbin-deletion-time>123</nc:trashbin-deletion-time>
            </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
          </d:response>
        </d:multistatus>
        """
        let entries = try MultiStatus(root: root, recovery: true).read(Data(response.utf8))
        let item = try XCTUnwrap(entries.first)
        XCTAssertEqual(item.name, "100% +.txt.d123")
        XCTAssertEqual(item.recovery?.trashName, "100% +.txt")
        XCTAssertEqual(item.recovery?.originalLocation, "folder/100% +.txt")
        XCTAssertEqual(item.recovery?.deletedAt, Date(timeIntervalSince1970: 123))
        XCTAssertNil(item.recovery?.size)
    }
}
