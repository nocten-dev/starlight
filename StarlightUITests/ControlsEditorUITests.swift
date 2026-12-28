import XCTest

@MainActor
final class ControlsEditorUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "-ui-screenshot", "stream",
            "-demo-controls", "full",
            "-demo-rail", "always"
        ]
    }

    private func openEditorFromRail() {
        let specialKeys = app.buttons["Special Keys"].firstMatch
        XCTAssertTrue(specialKeys.waitForExistence(timeout: 10), "stream rail Special Keys button missing")
        specialKeys.tap()

        let editControls = app.buttons["Edit Controls"].firstMatch
        XCTAssertTrue(editControls.waitForExistence(timeout: 5), "Edit Controls menu item missing")
        editControls.tap()

        XCTAssertTrue(app.buttons["editor-done"].waitForExistence(timeout: 5), "controls editor did not open")
    }

    func testEditDragPersistsAcrossReopenAndResetsToDefault() {
        app.launch()
        let video = app.descendants(matching: .any)["demo-video"].firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 15), "demo stream did not start")

        openEditorFromRail()

        let resetButton = app.buttons["editor-reset"].firstMatch
        XCTAssertTrue(resetButton.exists)
        resetButton.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))

        let buttonA = app.buttons["editor-control-buttonA"].firstMatch
        XCTAssertTrue(buttonA.waitForExistence(timeout: 5), "A button missing in editor")
        let initialFrame = buttonA.frame

        let start = buttonA.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let target = start.withOffset(CGVector(dx: -96, dy: -64))
        start.press(forDuration: 0.2, thenDragTo: target)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))

        let movedFrame = buttonA.frame
        let movedDistance = hypot(movedFrame.midX - initialFrame.midX, movedFrame.midY - initialFrame.midY)
        XCTAssertGreaterThan(movedDistance, 30, "expected A button to move from \(initialFrame) to near target, got \(movedFrame)")

        app.buttons["editor-done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["editor-done"].waitForNonExistence(timeout: 5), "editor did not close on Done")

        let liveButtonA = app.buttons["osc-buttonA"].firstMatch
        XCTAssertTrue(liveButtonA.waitForExistence(timeout: 5), "live A button missing after Done")
        XCTAssertEqual(liveButtonA.frame.midX, movedFrame.midX, accuracy: 4)
        XCTAssertEqual(liveButtonA.frame.midY, movedFrame.midY, accuracy: 4)

        openEditorFromRail()
        let reopenedA = app.buttons["editor-control-buttonA"].firstMatch
        XCTAssertTrue(reopenedA.waitForExistence(timeout: 5))
        XCTAssertEqual(reopenedA.frame.midX, movedFrame.midX, accuracy: 4, "moved position did not persist on reopen")
        XCTAssertEqual(reopenedA.frame.midY, movedFrame.midY, accuracy: 4, "moved position did not persist on reopen")

        app.buttons["editor-reset"].firstMatch.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))

        let resetFrame = reopenedA.frame
        XCTAssertEqual(resetFrame.midX, initialFrame.midX, accuracy: 4, "reset did not restore default X")
        XCTAssertEqual(resetFrame.midY, initialFrame.midY, accuracy: 4, "reset did not restore default Y")

        app.buttons["editor-done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["editor-done"].waitForNonExistence(timeout: 5))
    }
}
