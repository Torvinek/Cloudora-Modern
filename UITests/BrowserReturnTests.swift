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
        let browserButton = app.buttons["Continue in browser"]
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
        let diagnostics = app.buttons["server-diagnostics"]
        let tabBar = app.buttons["tab-settings"]
        for _ in 0..<8 {
            if diagnostics.isHittable && diagnostics.frame.maxY <= tabBar.frame.minY { break }
            app.swipeUp()
        }
        XCTAssertTrue(diagnostics.isHittable)
        XCTAssertLessThanOrEqual(diagnostics.frame.maxY, tabBar.frame.minY)
        let settingsPin = app.buttons["settings-pin"]
        for _ in 0..<8 {
            if settingsPin.isHittable { break }
            app.swipeDown()
        }
        XCTAssertTrue(settingsPin.waitForExistence(timeout: 20))
        settingsPin.tap()
        let pin = app.secureTextFields["pinNew"]
        XCTAssertTrue(pin.waitForExistence(timeout: 15))
        pin.tap()
        pin.typeText("471826")
        XCTAssertFalse(app.buttons["tab-settings"].isHittable)
        XCTAssertFalse(app.switches["pin-biometric-toggle"].isEnabled)
        let confirmation = app.secureTextFields["pinConfirm"]
        confirmation.tap()
        confirmation.typeText("471826")
        app.buttons["Set PIN"].tap()
        XCTAssertTrue(app.secureTextFields["pinCurrent"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.switches["pin-biometric-toggle"].exists)
        app.terminate()
        app.launch()
        let locked = app.secureTextFields["app-pin-unlock"]
        XCTAssertTrue(locked.waitForExistence(timeout: 15))
        let lockShot = XCTAttachment(screenshot: app.screenshot())
        lockShot.name = "Cloudora-lock"
        lockShot.lifetime = .keepAlways
        add(lockShot)
        locked.tap()
        locked.typeText("471826")
        app.buttons["Unlock"].tap()
        XCTAssertTrue(app.buttons["tab-settings"].waitForExistence(timeout: 15))
        app.buttons["tab-files"].tap()
        let audio = app.staticTexts["sample.wav"]
        XCTAssertTrue(audio.waitForExistence(timeout: 20))
        audio.tap()
        let clock = app.staticTexts["player-time"]
        XCTAssertTrue(clock.waitForExistence(timeout: 20))
        let advancing = NSPredicate { _, _ in
            guard clock.exists, let time = clock.value as? String else { return false }
            return time.contains(":") && time != "0:00"
        }
        let playback = XCTNSPredicateExpectation(predicate: advancing, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [playback], timeout: 20), .completed)
    }
}
