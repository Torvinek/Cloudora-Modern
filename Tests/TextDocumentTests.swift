import Foundation
import XCTest
@testable import Cloudora

final class TextDocumentTests: XCTestCase {
    func testReadAndWriteUTF8WithBOMAndCRLF() throws {
        let bytes = Data([0xef, 0xbb, 0xbf]) + Data("Zażółć\r\n空\r\n".utf8)
        let document = try TextDocument(data: bytes, revision: StrongETag("\"123\""))
        XCTAssertEqual(document.text, "Zażółć\r\n空\r\n")
        XCTAssertTrue(document.hasBOM)
        XCTAssertEqual(try document.bytes(for: document.text), bytes)
        XCTAssertThrowsError(try document.bytes(for: String(repeating: "ż", count: TextDocument.maxBytes)))
        XCTAssertThrowsError(try TextDocument(data: Data([0xff, 0xfe, 0x61])))
        XCTAssertThrowsError(try TextDocument(data: Data([0x61, 0x00, 0x62])))
    }

    func testOnlyStrongSingleETagsAreAccepted() {
        for tag in [nil, "", "*", "v1", "W/\"v1\"", "\"v1\", \"v2\"", "\"v1\"\r\n"] {
            XCTAssertNil(StrongETag(tag))
        }
        XCTAssertEqual(StrongETag(" \"V1\" ")?.value, "\"V1\"")
    }

    func testUTF16LinesAndTokenPrecedence() {
        let text = "let ż = \"// tekst 🙂\"\r\n// uwaga\rreturn 10\n"
        let layout = TextSyntax.layout(text, language: .swift)
        let nsText = text as NSString
        XCTAssertEqual(layout.lineStarts.count, 4)
        XCTAssertEqual(layout.line(at: nsText.range(of: "return").location), 3)
        XCTAssertEqual(layout.tokens.map { nsText.substring(with: $0.range) },
                       ["let", "\"// tekst 🙂\"", "// uwaga", "return", "10"])
        XCTAssertEqual(layout.tokens.map(\.style), [.keyword, .string, .comment, .keyword, .number])
    }
}
