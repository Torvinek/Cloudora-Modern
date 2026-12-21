import XCTest

final class BrowserReturnTests: XCTestCase {
    func testReturnFromBrowserAfterTermination() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let address = app.textFields.firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 45))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Cloudora-login"
        shot.lifetime = .keepAlways
        add(shot)
        address.tap()
        address.typeText("localhost:8443/cloud\n")
        let browserButton = app.buttons["sign-in"]
        browserButton.tap()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 40))
        // Kill the client while Safari owns the foreground; the UI fixture already has a grant.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["tab-settings"].waitForExistence(timeout: 60))
        for tab in ["Photos", "Favorites", "Transfers", "Settings", "Files"] {
            app.buttons["tab-" + tab.lowercased()].firstMatch.tap()
            XCTAssertTrue(app.navigationBars[tab].waitForExistence(timeout: 10))
        }
        addWebDAVAccountAndReturnToNextcloud(in: app)
        verifyPendingTransferSurvivesRelaunch(in: app)
        verifyDownloadMeasurement(in: app)
        let menu = app.buttons["file-actions:/sample.swift"]
        XCTAssertTrue(menu.waitForExistence(timeout: 15))
        menu.tap()
        app.buttons["Open in editor"].tap()
        let editor = app.textViews["code-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 15))
        XCTAssertTrue((editor.value as? String)?.contains("let greeting") == true)
        XCTAssertTrue(app.staticTexts["Read only"].exists)
        app.buttons["code-actions"].tap()
        app.buttons["Enable editing"].tap()
        editor.tap()
        editor.typeText("draft")
        XCTAssertTrue((editor.value as? String)?.contains("draft") == true)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 15))
        app.buttons["Close"].tap()
        app.buttons["tab-settings"].tap()
        let sky = revealSkyTheme(in: app)
        sky.tap()
        XCTAssertTrue(sky.isSelected)
        let diagnostics = app.buttons["server-diagnostics"]
        let tabBar = app.buttons["tab-settings"]
        for _ in 0..<8 {
            if diagnostics.isHittable && diagnostics.frame.maxY <= tabBar.frame.minY { break }
            app.swipeUp()
        }
        XCTAssertTrue(diagnostics.isHittable)
        XCTAssertLessThanOrEqual(diagnostics.frame.maxY, tabBar.frame.minY)
        diagnostics.tap()
        let status = app.descendants(matching: .any)["diagnostic-installation"].firstMatch
        for _ in 0..<4 {
            if status.waitForExistence(timeout: 3), status.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(status.isHittable)
        XCTAssertTrue(status.label.contains("32.0.0"))
        let settingsPin = app.buttons["settings-pin"]
        for _ in 0..<8 {
            if settingsPin.isHittable { break }
            app.swipeDown()
        }
        XCTAssertTrue(settingsPin.waitForExistence(timeout: 20))
        settingsPin.tap()
        let pin = app.buttons["pinNew"]
        XCTAssertTrue(pin.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["tab-settings"].isHittable)
        let setupShot = XCTAttachment(screenshot: app.screenshot())
        setupShot.name = "Cloudora-pin"
        setupShot.lifetime = .keepAlways
        add(setupShot)
        let fixturePIN = "471826"
        pin.tap()
        tapPIN(fixturePIN, app: app)
        XCTAssertTrue(app.buttons["pinConfirm"].isSelected)
        tapPIN(fixturePIN, app: app)
        let applyPIN = app.buttons["Set PIN"]
        if !applyPIN.isHittable { app.swipeUp() }
        applyPIN.tap()
        XCTAssertTrue(app.buttons["pinCurrent"].waitForExistence(timeout: 15))

        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["pin-key-1"].waitForExistence(timeout: 15))
        let lockShot = XCTAttachment(screenshot: app.screenshot())
        lockShot.name = "Cloudora-lock"
        lockShot.lifetime = .keepAlways
        add(lockShot)
        tapPIN(fixturePIN, app: app)
        app.buttons["Unlock"].tap()
        let settings = app.buttons["tab-settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        XCTAssertTrue(revealSkyTheme(in: app).isSelected)
        app.buttons["tab-files"].tap()
        let audio = app.staticTexts["sample.wav"]
        XCTAssertTrue(audio.waitForExistence(timeout: 20))
        audio.tap()
        let title = app.staticTexts["player-track-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        XCTAssertEqual(title.label, "sample.wav")
        let clock = app.staticTexts["player-time"]
        XCTAssertTrue(clock.waitForExistence(timeout: 20))
        let advancing = NSPredicate { _, _ in
            guard clock.exists, let time = clock.value as? String else { return false }
            return time.contains(":") && time != "0:00"
        }
        let playback = XCTNSPredicateExpectation(predicate: advancing, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [playback], timeout: 20), .completed)

        let next = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "track-next.wav"), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [next], timeout: 25), .completed)
        XCTAssertFalse(app.buttons["player-next-track"].isEnabled)
        XCTAssertTrue(app.buttons["player-previous-track"].isEnabled)
        let secondPlayback = XCTNSPredicateExpectation(predicate: advancing, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [secondPlayback], timeout: 15), .completed)

        app.buttons["player-queue"].tap()
        let first = app.buttons["player-queue-track-0"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["player-queue-track-1"].isSelected)
        first.tap()
        let back = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "sample.wav"), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [back], timeout: 10), .completed)
    }

    private func verifyDownloadMeasurement(in app: XCUIApplication) {
        let actions = app.buttons["file-actions:/speed-test.bin"]
        for _ in 0..<4 {
            if actions.waitForExistence(timeout: 3), actions.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(actions.isHittable)
        actions.tap()
        app.buttons["Measure download speed"].tap()
        XCTAssertTrue(app.staticTexts["network-measurement-speed"].waitForExistence(timeout: 30))
        app.buttons["Close"].tap()
        app.swipeDown()
    }

    private func verifyPendingTransferSurvivesRelaunch(in app: XCUIApplication) {
        let actions = app.buttons["file-actions:/queue-test.txt"]
        XCTAssertTrue(actions.waitForExistence(timeout: 20))
        actions.tap()
        app.buttons["Download and export"].tap()
        app.terminate()
        app.launch()
        let transfers = app.buttons["tab-transfers"]
        XCTAssertTrue(transfers.waitForExistence(timeout: 30))
        transfers.tap()
        XCTAssertTrue(app.staticTexts["/queue-test.txt"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Paused"].exists)
        app.buttons["tab-files"].tap()
    }

    private func addWebDAVAccountAndReturnToNextcloud(in app: XCUIApplication) {
        app.buttons["tab-settings"].tap()
        let add = app.buttons["Add account"]
        if !add.isHittable { app.swipeUp() }
        add.tap()
        let webDAV = app.buttons["WebDAV"]
        XCTAssertTrue(webDAV.waitForExistence(timeout: 10))
        webDAV.tap()
        let address = app.textFields["server-address"]
        address.tap()
        address.typeText("localhost:8443/webdav/public/")
        let login = app.textFields["server-login"]
        login.tap()
        login.typeText("dav")
        let password = app.secureTextFields["server-password"]
        password.tap()
        password.typeText("fixture\n")
        let signIn = app.buttons["sign-in"]
        if !signIn.isHittable { app.swipeUp() }
        signIn.tap()

        XCTAssertTrue(app.staticTexts["readme.txt"].waitForExistence(timeout: 25))
        XCTAssertFalse(app.buttons["tab-photos"].exists)
        XCTAssertFalse(app.buttons["tab-favorites"].exists)
        app.buttons["tab-settings"].tap()
        let nextcloud = app.buttons.containing(.staticText, identifier: "Nextcloud").firstMatch
        if !nextcloud.isHittable { app.swipeUp() }
        nextcloud.tap()
        XCTAssertTrue(app.buttons["tab-favorites"].waitForExistence(timeout: 15))
    }

    private func revealSkyTheme(in app: XCUIApplication) -> XCUIElement {
        let sky = app.buttons["theme-choice-sky"]
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.74))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.50))
        for _ in 0..<4 {
            if sky.exists && sky.isHittable { break }
            start.press(forDuration: 0.08, thenDragTo: end)
        }
        // A button in a lazy Form may appear a moment after scrolling ends.
        XCTAssertTrue(sky.waitForExistence(timeout: 8))
        return sky
    }

    private func tapPIN(_ pin: String, app: XCUIApplication) {
        for digit in pin {
            let key = app.buttons["pin-key-\(digit)"]
            if !key.isHittable { app.swipeUp() }
            XCTAssertTrue(key.isHittable)
            key.tap()
        }
    }
}
