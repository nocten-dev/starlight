import XCTest

/// Verifies starlight:// deep links against the demo host list ("Desk PC" has Steam Big Picture running).
@MainActor
final class DeepLinkUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    func testStreamDeepLinkOnBusyHostShowsQuitAndStartPrompt() throws {
        app.launchArguments = ["-ui-screenshot", "host-list"]
        app.launch()

        let deskRow = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Desk PC'")).firstMatch
        XCTAssertTrue(deskRow.waitForExistence(timeout: 10), "demo host list did not load")

        let url = try XCTUnwrap(URL(string: "starlight://stream?host=Desk%20PC&app=Hades%20II"))
        app.open(url)

        let prompt = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Quit Steam Big Picture and start Hades II?'")).firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 10), "deep link did not show busy-host prompt")
    }

    func testUnknownHostDeepLinkShowsShortLibraryNotice() throws {
        app.launchArguments = ["-ui-screenshot", "host-list"]
        app.launch()

        let deskRow = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Desk PC'")).firstMatch
        XCTAssertTrue(deskRow.waitForExistence(timeout: 10), "demo host list did not load")

        let url = try XCTUnwrap(URL(string: "starlight://stream?host=Missing%20PC&app=Steam"))
        app.open(url)

        let notice = app.staticTexts
            .matching(NSPredicate(format: "label CONTAINS 'Missing PC'")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 10), "unknown host link did not show notice")
    }
}
