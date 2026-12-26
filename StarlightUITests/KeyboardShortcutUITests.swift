import XCTest

/// Real key events through the app's menu commands, the same path a hardware keyboard takes.
@MainActor
final class KeyboardShortcutUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "keyboard shortcuts are an iPad feature")
        app = XCUIApplication()
    }

    private func launch(_ screen: String) {
        app.launchArguments = ["-ui-screenshot", screen]
        app.launch()
    }

    private func closeSheet(titled title: String, with button: String) {
        let close = app.navigationBars[title].buttons[button]
        XCTAssertTrue(close.waitForExistence(timeout: 5), "\(title) has no \(button) button")
        close.tap()
        XCTAssertTrue(app.navigationBars[title].waitForNonExistence(timeout: 5), "\(title) did not close")
    }

    func testCommandNOpensAddHostAndCommandCommaOpensSettings() {
        launch("host-list")
        XCTAssertTrue(app.navigationBars["Starlight"].waitForExistence(timeout: 10) || app.staticTexts["Desk PC"].waitForExistence(timeout: 10))

        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(app.navigationBars["Add Host"].waitForExistence(timeout: 5), "Cmd+N did not open Add Host")
        closeSheet(titled: "Add Host", with: "Cancel")

        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5), "Cmd+, did not open Settings")
        closeSheet(titled: "Settings", with: "Done")
    }

    func testShortcutsStayShutWhileStreaming() {
        launch("stream")
        XCTAssertTrue(app.descendants(matching: .any)["demo-video"].firstMatch.waitForExistence(timeout: 10), "demo stream did not start")

        app.typeKey("n", modifierFlags: .command)
        app.typeKey(",", modifierFlags: .command)
        // a sheet asked for under a stream would only show once the stream is gone
        let disconnect = app.buttons["Disconnect"]
        XCTAssertTrue(disconnect.waitForExistence(timeout: 5), "no Disconnect button to leave the stream with")
        disconnect.tap()
        XCTAssertTrue(app.descendants(matching: .any)["demo-video"].firstMatch.waitForNonExistence(timeout: 10), "the stream did not close")
        XCTAssertFalse(app.navigationBars["Add Host"].waitForExistence(timeout: 3), "Cmd+N queued Add Host during a stream")
        XCTAssertFalse(app.navigationBars["Settings"].exists, "Cmd+, queued Settings during a stream")
    }
}
