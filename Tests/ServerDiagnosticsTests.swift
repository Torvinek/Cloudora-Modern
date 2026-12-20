import XCTest
@testable import Cloudora

final class ServerDiagnosticsTests: XCTestCase {
    func testStatusDistinguishesNormalOperationAndMaintenance() throws {
        let response = """
        {"installed":true,"maintenance":false,"needsDbUpgrade":false,"versionstring":"32.0.0"}
        """
        let decoder = JSONDecoder()
        let status = try decoder.decode(NextcloudStatus.self, from: Data(response.utf8))
        XCTAssertEqual(status.result, .success(version: "32.0.0"))

        let maintenance = response.replacingOccurrences(of: "\"maintenance\":false", with: "\"maintenance\":true")
        let updated = try decoder.decode(NextcloudStatus.self, from: Data(maintenance.utf8))
        XCTAssertEqual(updated.result, .warning(tr("diagnosticMaintenance")))
    }

    func testErrorsRemainSpecificAndExcludeRequestDetails() {
        let failingURL = URL(string: "https://cloud.example.org/private-marker")!
        let error = URLError(.cannotFindHost, userInfo: [NSURLErrorFailingURLErrorKey: failingURL])
        XCTAssertEqual(ServerCheck.failureDescription(error), tr("diagnosticDNS"))
        XCTAssertEqual(ServerCheck.failureDescription(URLError(.timedOut)), tr("diagnosticTimeout"))
        XCTAssertEqual(ServerCheck.failureDescription(URLError(.serverCertificateUntrusted)), tr("tlsError"))
        XCTAssertEqual(ServerCheck.failureDescription(CloudError.http(302)), tr("diagnosticRedirect"))
        XCTAssertEqual(ServerCheck.failureDescription(CloudError.http(401)), tr("unauthorized"))
    }
}
