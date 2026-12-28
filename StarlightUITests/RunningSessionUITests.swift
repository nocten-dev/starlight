import XCTest

/// The demo host "Desk PC" has Steam Big Picture running (id 101), so these
/// check what a session already running on the host looks like.
@MainActor
final class RunningSessionUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ screen: String, extra: [String] = []) {
        app.launchArguments = ["-ui-screenshot", screen] + extra
        app.launch()
    }

    private func element(_ label: String, in query: XCUIElementQuery) -> XCUIElement {
        query.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    func testHostStatusNamesTheRunningApp() {
        launch("host-list")
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Streaming Steam Big Picture'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "host row does not name the running app")
        XCTAssertTrue(row.label.hasPrefix("Desk PC, Streaming Steam Big Picture"), row.label)
    }

    func testRunningTileShowsBadgeWithResumeAndQuit() {
        launch("host-detail")
        let tile = app.buttons.matching(NSPredicate(format: "label == 'Steam Big Picture, currently running'")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "running tile has no badge label")
        XCTAssertTrue(app.staticTexts["Currently Running"].exists)
        XCTAssertTrue(element("Resume", in: app.buttons).exists, "banner has no Resume")
        XCTAssertTrue(element("Quit", in: app.buttons).exists, "banner has no Quit")
    }

    func testTappingAnotherAppAsksToQuitAndStart() {
        launch("host-detail")
        let other = element("Hades II", in: app.buttons)
        XCTAssertTrue(other.waitForExistence(timeout: 10))
        other.tap()

        let title = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Quit Steam Big Picture and start Hades II?'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "no quit-and-start prompt")
        XCTAssertTrue(element("Quit and Start Hades II", in: app.buttons).exists)

        // a popover (ipad, duo) has no cancel button, a sheet does
        let cancel = element("Cancel", in: app.buttons)
        if cancel.exists {
            cancel.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.96)).tap()
        }
        let confirm = element("Quit and Start Hades II", in: app.buttons)
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5), "cancel left the prompt open")
        XCTAssertTrue(app.staticTexts["Currently Running"].exists, "cancel changed the running state")
    }

    func testTappingTheRunningAppResumesWithoutAsking() {
        launch("host-detail")
        let running = app.buttons.matching(NSPredicate(format: "label == 'Steam Big Picture, currently running'")).firstMatch
        XCTAssertTrue(running.waitForExistence(timeout: 10))
        running.tap()
        XCTAssertFalse(app.staticTexts["Quit Steam Big Picture and start Steam Big Picture?"].waitForExistence(timeout: 2))
    }

    func testRefusedLaunchShowsSessionStillRunning() {
        launch("stream", extra: ["-demo-refused"])
        XCTAssertTrue(app.staticTexts["Session Still Running"].waitForExistence(timeout: 10), "no refusal card")
        let message = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Steam Big Picture running from an earlier stream'")).firstMatch
        XCTAssertTrue(message.exists, "refusal card does not name the running app")
        XCTAssertTrue(element("Close", in: app.buttons).exists)
        XCTAssertTrue(element("Quit Steam Big Picture", in: app.buttons).exists)
        XCTAssertFalse(app.staticTexts["Connection Error"].exists, "the generic message is still showing")
    }
}
