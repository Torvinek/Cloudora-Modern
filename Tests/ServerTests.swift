import XCTest
@testable import Cloudora

final class ServerTests: XCTestCase {
    func testDisposableNextcloud() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["CLOUDORA_TEST_SERVER"], let password = env["NC_TEST_PASSWORD"] else {
            throw XCTSkip("Requires the disposable integration server")
        }
        let url = try Paths.server(address)
        let flow = try await LoginFlow.start(url)
        do {
            _ = try await HTTP.loginPost(flow.poll.endpoint, fields: ["token": flow.poll.token])
            XCTFail("Pending login should return 404")
        } catch CloudError.http(404) {}
        let browser = Process()
        browser.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        browser.arguments = ["python3", "scripts/approve_test_login.py", flow.login.absoluteString]
        try browser.run()
        browser.waitUntilExit()
        XCTAssertEqual(browser.terminationStatus, 0)
        guard browser.terminationStatus == 0 else { throw CloudError.permission }
        let credentials = try await flow.wait(for: url)
        XCTAssertNotEqual(credentials.appPassword, password)
        let api = Nextcloud(account: Account(server: url, login: credentials.loginName, password: credentials.appPassword, uid: "tester"))
        let provider: any StorageProvider = api
        XCTAssertTrue(provider.capabilities.contains(.favorites))
        let profile = try await api.profile()
        XCTAssertEqual(profile.id, "tester")
        let folder = "/Alpha " + UUID().uuidString
        try await provider.perform(.createFolder(folder))
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let target = local.appendingPathExtension("copy")
        defer { try? FileManager.default.removeItem(at: local); try? FileManager.default.removeItem(at: target) }
        let payload = Data("Cloudora integration".utf8)
        try payload.write(to: local)
        let path = folder + "/100% + ż.txt"
        try await provider.upload(local, to: path, wifiOnly: false, meter: nil)
        let rows = try await provider.children(at: folder)
        XCTAssertEqual(rows.map(\.path), [path])
        try await provider.download(path, to: target, meter: nil)
        XCTAssertEqual(try Data(contentsOf: target), payload)
        let opened = try await api.openText(at: path)
        XCTAssertEqual(opened.text, "Cloudora integration")
        XCTAssertNotNil(opened.revision)
        _ = try await api.saveText(opened.bytes(for: "Autor A · żółć"), at: path, matching: opened, wifiOnly: false)
        do {
            _ = try await api.saveText(opened.bytes(for: "Autor B"), at: path, matching: opened, wifiOnly: false)
            XCTFail("The original snapshot must not overwrite the modified document")
        } catch TextProblem.conflict {}
        let current = try await api.openText(at: path)
        XCTAssertEqual(current.text, "Autor A · żółć")
        XCTAssertNotNil(current.revision)
        _ = try await api.saveText(current.bytes(for: "Aktualny szkic"), at: path, matching: current, wifiOnly: false)
        let updated = try await api.openText(at: path)
        XCTAssertEqual(updated.text, "Aktualny szkic")
        try await provider.perform(.copy(path, to: path + ".copy"))
        try await provider.perform(.move(path + ".copy", to: path + ".moved"))
        try await api.setFavorite(true, at: path)
        let favorites = try await api.list(.favorites)
        XCTAssertTrue(favorites.contains { $0.path == path })
        _ = try await api.share(path)
        _ = try await api.list(.photos(10))
        _ = try await api.serverVersion()
        try await provider.perform(.delete(folder))
    }
}
