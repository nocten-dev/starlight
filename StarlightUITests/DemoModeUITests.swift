import XCTest

/// No launch arguments, so this is the way in that a release build has.
@MainActor
final class DemoModeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    func testTypingDemoInAddHostReachesTheLibraryAndAStream() {
        let addHost = app.buttons["Add Host"].firstMatch
        XCTAssertTrue(addHost.waitForExistence(timeout: 10), "no Add Host button")
        addHost.tap()

        let address = app.textFields["Host IP address or hostname"]
        XCTAssertTrue(address.waitForExistence(timeout: 5), "Add Host did not open")
        address.tap()
        address.typeText("demo")
        app.navigationBars["Add Host"].buttons["Add"].tap()

        let game = app.buttons.matching(NSPredicate(format: "label == 'Veloren, currently running'")).firstMatch
        XCTAssertTrue(game.waitForExistence(timeout: 10), "demo library did not open")
        game.tap()

        let video = app.descendants(matching: .any)["demo-video"].firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 10), "demo stream did not start")

        let disconnect = app.buttons["Disconnect"].firstMatch
        XCTAssertTrue(disconnect.waitForExistence(timeout: 5), "no Disconnect button")
        disconnect.tap()
        XCTAssertTrue(video.waitForNonExistence(timeout: 10), "the stream did not close")
        XCTAssertTrue(game.waitForExistence(timeout: 5), "did not return to the library")

        let back = app.navigationBars.buttons["BackButton"].firstMatch
        if back.exists { back.tap() }
        let offline = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Studio Rig' AND label CONTAINS 'Offline'")).firstMatch
        XCTAssertTrue(offline.waitForExistence(timeout: 5), "Studio Rig is not offline")

        app.staticTexts["Living Room"].firstMatch.tap()
        let pair = app.buttons["Pair with Living Room"].firstMatch
        XCTAssertTrue(pair.waitForExistence(timeout: 5), "no pair button")
        pair.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Pairing PIN"].firstMatch.waitForExistence(timeout: 5), "no pin")
        XCTAssertTrue(app.staticTexts["Waiting for Living Room…"].exists, "pairing sheet is not waiting")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(pair.waitForExistence(timeout: 5), "pairing sheet did not close")
    }
}
