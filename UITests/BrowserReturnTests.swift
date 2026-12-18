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
    }
}
