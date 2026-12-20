import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import Cloudora

final class ServerTests: XCTestCase {
    func testAccountQuotaUsesNextcloudUnits() throws {
        let data = Data(#"{"used":1073741824,"total":214748364800,"quota":268435456000}"#.utf8)
        let quota = try JSONDecoder().decode(Profile.Quota.self, from: data)
        XCTAssertEqual(quota.limit, 250 * 1_073_741_824)
        XCTAssertEqual(quota.used, 1_073_741_824)
        XCTAssertEqual(Profile.Quota.formattedBytes(try XCTUnwrap(quota.limit)).prefix(3), "250")
        XCTAssertFalse(quota.isUnlimited)
    }

    func testAccountQuotaDistinguishesUnlimitedAndMissingLimit() throws {
        let responses = [
            (#"{"used":0,"total":1073741824,"quota":-3}"#, true),
            (#"{"used":0,"quota":"none"}"#, true),
            (#"{"used":0,"total":1073741824}"#, false)
        ]
        for (response, isUnlimited) in responses {
            let quota = try JSONDecoder().decode(Profile.Quota.self, from: Data(response.utf8))
            XCTAssertNil(quota.limit)
            XCTAssertEqual(quota.isUnlimited, isUnlimited)
        }
    }

    func testExistingAccountAndWebDAVAccountRoundTrip() throws {
        let legacy = Data(#"{"id":"D0F00272-9F32-4939-AE39-A23CE45C6FC4","server":"https://cloud.example.org","login":"tester","password":"fixture","uid":"tester"}"#.utf8)
        let decoder = JSONDecoder()
        let oldAccount = try decoder.decode(Account.self, from: legacy)
        XCTAssertEqual(oldAccount.kind, .nextcloud)

        let endpoint = try Paths.server("https://files.example.org:8443/share/Projekt%20A/")
        let account = Account(server: endpoint, login: "tester", password: "fixture", uid: "tester", kind: .webDAV)
        let saved = try decoder.decode(Account.self, from: JSONEncoder().encode(account))
        XCTAssertEqual(saved.kind, .webDAV)
        XCTAssertEqual(saved.id, account.id)
        let dav = WebDAV(account: saved)
        XCTAssertEqual(dav.root.absoluteString, "https://files.example.org:8443/share/Projekt%20A/")
        XCTAssertEqual(dav.capabilities, [.httpResources])
        XCTAssertThrowsError(try dav.request(URL(string: "https://files.example.org/share/")!, "GET"))
    }

    func testWebDAVConnectionAndFileOperations() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["CLOUDORA_TEST_SERVER"], let password = env["NC_TEST_PASSWORD"] else {
            throw XCTSkip("Requires the disposable integration server")
        }
        let endpoint = try Paths.server(address + "/remote.php/dav/files/tester")
        let dav = WebDAV(account: Account(server: endpoint, login: "tester", password: password,
                                         uid: "tester", kind: .webDAV))
        let invalid = WebDAV(account: Account(server: endpoint, login: "tester", password: "invalid",
                                             uid: "tester", kind: .webDAV))
        do {
            try await invalid.validateRoot()
            XCTFail("WebDAV rejected credentials must prevent connecting")
        } catch CloudError.http(401) {}
        try await dav.validateRoot()
        let checks = await ServerCheck.run(for: dav.account)
        XCTAssertEqual(checks.map(\.service), [.webDAV])
        XCTAssertEqual(checks.first?.result, .success())

        let folder = "/WebDAV test " + UUID().uuidString
        try await dav.perform(.createFolder(folder))
        let rootEntries = try await dav.children(at: "")
        XCTAssertTrue(rootEntries.contains { $0.path == folder && $0.folder })
        let file = folder + "/100% ż.txt"
        let renamed = folder + "/renamed.txt"
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let downloaded = local.appendingPathExtension("download")
        defer {
            try? FileManager.default.removeItem(at: local)
            try? FileManager.default.removeItem(at: downloaded)
        }
        let payload = Data("WebDAV transfer".utf8)
        try payload.write(to: local)
        try await dav.upload(local, to: file, wifiOnly: false, meter: nil)
        try await dav.perform(.copy(file, to: file + ".copy"))
        try await dav.perform(.move(file + ".copy", to: renamed))
        let entries = try await dav.children(at: folder)
        XCTAssertEqual(Set(entries.map(\.path)), Set([file, renamed]))
        try await dav.download(renamed, to: downloaded, meter: nil)
        XCTAssertEqual(try Data(contentsOf: downloaded), payload)
        try await dav.perform(.delete(folder, folder: true))
        let afterDelete = try await dav.children(at: "")
        XCTAssertFalse(afterDelete.contains { $0.path == folder })
    }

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
        let credentials = try await flow.wait(for: url, until: Date().addingTimeInterval(45))
        XCTAssertNotEqual(credentials.appPassword, password)
        let api = Nextcloud(account: Account(server: url, login: credentials.loginName, password: credentials.appPassword, uid: "tester"))
        let provider: any StorageProvider = api.files
        XCTAssertTrue(provider.capabilities.contains(.favorites))
        let profile = try await api.profile()
        XCTAssertEqual(profile.id, "tester")
        XCTAssertEqual(profile.quota?.limit, 250 * 1_073_741_824)
        let checks = await ServerCheck.run(for: api.account)
        XCTAssertEqual(checks.map(\.service), [.installation, .ocs, .webDAV])
        if case .success(let version) = checks.first?.result {
            XCTAssertFalse(version?.isEmpty ?? true)
        } else {
            XCTFail("Nextcloud status must return the server version")
        }
        XCTAssertEqual(checks.dropFirst().map(\.result), [.success(), .success()])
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
        var rangeRequest = try provider.mediaRequest(for: path)
        let range = try MediaRange(first: 3, length: 5, toEnd: false)
        range.apply(to: &rangeRequest, revision: nil)
        let (body, response) = try await HTTP.session.data(for: rangeRequest)
        let reported = try range.validate(response)
        XCTAssertEqual(reported.length, Int64(payload.count))
        XCTAssertEqual(reported.bytes, 5)
        XCTAssertEqual(body, payload.subdata(in: 3..<8))
        do {
            let measurement = try await DownloadMeasurement.run(provider.mediaRequest(for: path),
                                                                revision: nil, size: Int64(payload.count))
            XCTAssertEqual(measurement.bytes, Int64(payload.count - 1))
            XCTAssertGreaterThan(measurement.megabitsPerSecond, 0)
        } catch {
            var diagnostic = try provider.mediaRequest(for: path)
            diagnostic.setValue("bytes=1-\(payload.count - 1)", forHTTPHeaderField: "Range")
            diagnostic.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            let (data, reply) = try await HTTP.session.data(for: diagnostic)
            let response = reply as? HTTPURLResponse
            XCTFail("Measurement failed: \(error), diagnostic response \(response?.statusCode ?? 0), \(data.count) bytes")
        }
        let recovery = try await api.recoveryFeatures()
        XCTAssertTrue(recovery?.trash == true)
        XCTAssertTrue(recovery?.versions == true)
        let fileID = try XCTUnwrap(rows.first?.details?.fileID)
        // Nextcloud may reuse a revision timestamp for overwrites in the same second.
        try await Task.sleep(nanoseconds: 1_200_000_000)
        let opened = try await provider.openText(at: path)
        XCTAssertEqual(opened.text, "Cloudora integration")
        XCTAssertNotNil(opened.revision)
        _ = try await provider.saveText(opened.bytes(for: "Autor A · żółć"), at: path, matching: opened, wifiOnly: false)
        do {
            _ = try await provider.saveText(opened.bytes(for: "Autor B"), at: path, matching: opened, wifiOnly: false)
            XCTFail("The original snapshot must not overwrite the modified document")
        } catch TextProblem.conflict {}
        let current = try await provider.openText(at: path)
        XCTAssertEqual(current.text, "Autor A · żółć")
        XCTAssertNotNil(current.revision)
        _ = try await provider.saveText(current.bytes(for: "Aktualny szkic"), at: path, matching: current, wifiOnly: false)
        let updated = try await provider.openText(at: path)
        XCTAssertEqual(updated.text, "Aktualny szkic")
        try await provider.perform(.copy(path, to: path + ".copy"))
        try await provider.perform(.move(path + ".copy", to: path + ".moved"))
        try await api.setFavorite(true, at: path)
        let favorites = try await api.list(.favorites)
        XCTAssertTrue(favorites.contains { $0.path == path })
        _ = try await api.share(path)
        _ = try await api.list(.photos(10))
        _ = try await api.serverVersion()
        print("Recovery integration: list versions")
        let snapshots = try await api.versions(for: fileID, path: path)
        let older = try XCTUnwrap(snapshots.previous.first)
        XCTAssertNotNil(older.date)
        XCTAssertNotNil(older.size)
        let historical = local.appendingPathExtension("history")
        defer { try? FileManager.default.removeItem(at: historical) }
        print("Recovery integration: download prior version")
        try await api.downloadVersion(older.id, for: fileID, to: historical)
        let oldBytes = try Data(contentsOf: historical)
        XCTAssertNotEqual(oldBytes, Data("Aktualny szkic".utf8))
        print("Recovery integration: restore prior version")
        try await api.restoreVersion(older.id, for: fileID)
        print("Recovery integration: verify restored version")
        let restoredVersion = try await provider.openText(at: path)
        XCTAssertEqual(Data(restoredVersion.text.utf8), oldBytes)
        try await provider.perform(.delete(path))
        print("Recovery integration: list trash")
        let trash = try await api.trashItems()
        let deleted = try XCTUnwrap(trash.first { $0.name == "100% + ż.txt" })
        XCTAssertNotNil(deleted.deletedAt)
        XCTAssertTrue(deleted.originalLocation?.contains(folder.dropFirst()) == true)
        print("Recovery integration: restore trashed file")
        try await api.restoreTrash(deleted.id)
        print("Recovery integration: verify restored trash file")
        let restoredTrash = try await provider.openText(at: path)
        XCTAssertEqual(restoredTrash.text, restoredVersion.text)

        try await provider.perform(.delete(path))
        let secondTrash = try await api.trashItems()
        let again = try XCTUnwrap(secondTrash.first { $0.name == "100% + ż.txt" })
        print("Recovery integration: delete trash item")
        try await api.deleteTrash(again.id)
        let afterDelete = try await api.trashItems()
        XCTAssertFalse(afterDelete.contains { $0.id == again.id })

        // The entire account and server are disposable test fixtures.
        try await provider.perform(.delete(folder, folder: true))
        print("Recovery integration: empty trash")
        try await api.emptyTrash()
        print("Recovery integration: verify empty trash")
        let afterEmpty = try await api.trashItems()
        XCTAssertTrue(afterEmpty.isEmpty)
    }
}
