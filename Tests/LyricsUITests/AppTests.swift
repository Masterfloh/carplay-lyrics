import XCTest

/// Runs the real app against invented services inside the app. No test talks to Spotify or LRCLIB.
final class AppTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func launch(_ arguments: [String] = ["-fake-services", "-reset"]) -> XCUIApplication {
        let app = XCUIApplication(); app.launchArguments = arguments; app.launch()
        return app
    }
    @MainActor private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = "phone-" + name; attachment.lifetime = .keepAlways; add(attachment)
    }
    @MainActor private func tab(_ app: XCUIApplication, _ name: String) { app.tabBars.buttons[name].tap() }
    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.exists && element.isHittable, "\(element) not reachable")
    }
    @MainActor private func wait(_ timeout: TimeInterval = 10, for condition: @escaping () -> Bool, _ message: String) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertTrue(condition(), message)
    }
    @MainActor private func enterClientID(_ app: XCUIApplication, _ text: String) {
        tab(app, "Settings")
        let field = app.textFields["client-id"]
        XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText(text + "\n")
    }

    @MainActor func testFirstLaunchExplainsWhatToDo() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["Connect Spotify first"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["start-session"].isEnabled); XCTAssertTrue(app.buttons["start-demo"].isEnabled)
        shot(app, "first-launch")
    }
    @MainActor func testDemoAdvancesAndStops() {
        let app = launch()
        app.buttons["start-demo"].tap()
        let line = app.staticTexts["current-line"]
        XCTAssertTrue(line.waitForExistence(timeout: 10)); XCTAssertTrue(app.staticTexts["demo-counter"].exists)
        let first = line.label
        wait(for: { line.exists && line.label != first }, "The demo has to reach its next line within 6 seconds")
        shot(app, "demo")
        app.buttons["stop-session"].tap()
        XCTAssertTrue(app.buttons["start-demo"].waitForExistence(timeout: 10))
    }
    @MainActor func testLoginSessionRestartAndLogout() {
        var app = launch()
        enterClientID(app, "ui-test-client")
        app.buttons["connect-spotify"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["connected"].waitForExistence(timeout: 10))
        tab(app, "Now Playing")
        let line = app.staticTexts["current-line"]
        XCTAssertTrue(line.waitForExistence(timeout: 15)); XCTAssertTrue(line.label.hasPrefix("Invented line")); XCTAssertEqual(app.staticTexts["artist"].label, "The Inventions")
        shot(app, "spotify")
        app.terminate()

        app = launch(["-fake-services"])
        XCTAssertTrue(app.staticTexts["current-line"].waitForExistence(timeout: 15), "With a saved login the session starts by itself")
        tab(app, "Diagnostics")
        reveal(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'cut off'")).firstMatch, in: app)
        tab(app, "Settings")
        XCTAssertEqual(app.textFields["client-id"].value as? String, "ui-test-client")
        app.buttons["disconnect-spotify"].tap()
        XCTAssertTrue(app.buttons["connect-spotify"].waitForExistence(timeout: 10))
        tab(app, "Now Playing"); XCTAssertTrue(app.staticTexts["Connect Spotify first"].waitForExistence(timeout: 10))
    }
    @MainActor func testWrongClientIDExplainsItself() {
        let app = launch()
        enterClientID(app, "wrong")
        app.buttons["connect-spotify"].tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10)); XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS 'rejected the Client ID'")).firstMatch.exists)
        alert.buttons["OK"].tap(); XCTAssertTrue(app.buttons["connect-spotify"].isEnabled)
    }
    @MainActor func testSettingsSurviveRestart() {
        var app = launch()
        tab(app, "Settings")
        app.segmentedControls["preset"].buttons["Big"].tap()
        let offset = app.steppers["offset"]
        for _ in 0..<5 { offset.buttons["offset-Decrement"].tap() }
        XCTAssertTrue(app.steppers["Lyrics offset, -0.5 s"].waitForExistence(timeout: 3)); shot(app, "settings")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        app.terminate(); app = launch(["-fake-services"]); tab(app, "Settings")
        XCTAssertTrue(app.steppers["Lyrics offset, -0.5 s"].waitForExistence(timeout: 5)); XCTAssertTrue(app.segmentedControls["preset"].buttons["Big"].isSelected)
    }
    @MainActor func testSelfTestReportsEveryCheck() {
        let app = launch()
        tab(app, "Diagnostics"); app.buttons["self-test"].tap()
        for name in ["App Group", "Keychain", "Background audio", "Live Activity", "Network and LRCLIB", "Spotify", "Widget"] {
            XCTAssertTrue(app.descendants(matching: .any)["check-" + name].waitForExistence(timeout: 25), "\(name) is missing")
        }
        shot(app, "self-test")
        for name in ["App Group", "Keychain", "Background audio", "Network and LRCLIB"] {
            XCTAssertEqual(app.descendants(matching: .any)["check-" + name].value as? String, "PASS", name)
        }
        reveal(app.buttons["export-report"], in: app); app.buttons["export-report"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Report copied'")).firstMatch.waitForExistence(timeout: 10))
    }
}
