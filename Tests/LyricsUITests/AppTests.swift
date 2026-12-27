import XCTest

final class AppTests: XCTestCase {
    @MainActor func testDemoSettingsDiagnosticsAndRestart() {
        let app = XCUIApplication(); app.launch()
        XCTAssertTrue(app.buttons["start-demo"].waitForExistence(timeout: 10))
        app.buttons["start-demo"].tap()
        XCTAssertTrue(app.staticTexts["demo-counter"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Settings"].tap()
        let client = app.textFields["client-id"]
        XCTAssertTrue(client.waitForExistence(timeout: 5))
        client.tap(); client.typeText("ui-test-client")
        app.swipeUp(); app.buttons["save-settings"].tap()
        app.tabBars.buttons["Diagnostics"].tap()
        XCTAssertTrue(app.buttons["self-test"].waitForExistence(timeout: 5))
        app.terminate(); app.launch()
        app.tabBars.buttons["Settings"].tap()
        XCTAssertEqual(app.textFields["client-id"].value as? String, "ui-test-client")
        app.tabBars.buttons["Now Playing"].tap()
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "phone-now-playing"; shot.lifetime = .keepAlways; add(shot)
    }
}
