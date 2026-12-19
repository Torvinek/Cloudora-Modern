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
    }
}
