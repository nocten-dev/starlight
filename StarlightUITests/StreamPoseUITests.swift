import XCTest

@MainActor
final class StreamPoseUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-ui-screenshot", "stream"]
    }

    private func settle(_ seconds: TimeInterval = 1.5) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func enter(angle: CGFloat, portrait: Bool) throws {
        let hinge = try XCTUnwrap(XCUIDevice.shared.hinge, "needs the iPhone Duo simulator")
        app.launch()
        hinge.angle = .pi
        settle(2)
        hinge.angle = angle
        settle(3)
        XCTAssertTrue(videoCard.waitForExistence(timeout: 10))
        for orientation in [UIDeviceOrientation.portrait, .landscapeRight, .landscapeLeft] {
            if (window.height > window.width) == portrait { break }
            XCUIDevice.shared.orientation = orientation
            settle(2)
        }
        XCTAssertEqual(window.height > window.width, portrait, "could not rotate the simulator")
    }

    private func snapshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["POSE_SHOT_DIR"] else { return }
        let data = app.windows.firstMatch.screenshot().pngRepresentation
        try? data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("verify-pose-\(name).png"))
    }

    private var window: CGRect { app.windows.firstMatch.frame }
    private var videoCard: XCUIElement { app.descendants(matching: .any)["demo-video"].firstMatch }
    private var video: CGRect { videoCard.frame }

    func testUprightPutsVideoInTopHalfAndGamepadBelow() throws {
        try enter(angle: .pi, portrait: true)
        snapshot("upright")
        XCTAssertLessThan(window.width, window.height)
        XCTAssertLessThanOrEqual(video.maxY, window.midY + 1)
        XCTAssertTrue(app.buttons["A"].exists)
        XCTAssertGreaterThan(app.buttons["A"].frame.minY, window.midY)
    }

    func testLaptopPutsVideoOnRaisedHalfAndDeckBelow() throws {
        try enter(angle: 1.8, portrait: true)
        snapshot("laptop")
        XCTAssertLessThan(window.width, window.height)
        XCTAssertLessThanOrEqual(video.maxY, window.midY)
        XCTAssertTrue(app.buttons["A"].exists)
        XCTAssertGreaterThan(app.buttons["A"].frame.minY, window.midY)
    }

    func testLaptopDeckSwitchesBetweenGamepadTrackpadAndKeyboard() throws {
        try enter(angle: 1.8, portrait: true)
        XCTAssertTrue(app.buttons["Trackpad"].exists)
        app.buttons["Trackpad"].tap()
        XCTAssertTrue(app.staticTexts["Drag to move, tap to click, two fingers to scroll or right click"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["A"].exists)
        snapshot("laptop-trackpad")
        app.buttons["Keyboard"].tap()
        XCTAssertTrue(app.staticTexts["Typing goes to the PC"].waitForExistence(timeout: 3))
        snapshot("laptop-keyboard")
        app.buttons["Gamepad"].tap()
        XCTAssertTrue(app.buttons["A"].waitForExistence(timeout: 3))
    }

    func testBookKeepsVideoOffTheHinge() throws {
        try enter(angle: 1.8, portrait: false)
        snapshot("book")
        XCTAssertGreaterThan(window.width, window.height)
        XCTAssertLessThanOrEqual(video.maxX, window.midX)
        XCTAssertGreaterThan(app.buttons["A"].frame.minX, window.midX)
    }

    func testFlatLandscapeKeepsControlsOverVideo() throws {
        try enter(angle: .pi, portrait: false)
        snapshot("flat-landscape")
        XCTAssertGreaterThan(window.width, window.height)
        XCTAssertGreaterThan(video.width, window.width * 0.6)
        XCTAssertTrue(app.buttons["A"].exists)
    }

    func testOuterDisplayKeepsControlsOverVideo() throws {
        try enter(angle: 0, portrait: false)
        snapshot("outer")
        XCTAssertGreaterThan(window.width, window.height)
        XCTAssertTrue(app.buttons["A"].exists)
    }

    func testTentFillsOuterDisplayAndShowsOnlyTheRailWhenTouched() throws {
        try enter(angle: 0.5, portrait: false)
        snapshot("tent")
        XCTAssertGreaterThan(window.width, window.height)
        XCTAssertGreaterThanOrEqual(video.width, window.width - 1)
        XCTAssertFalse(app.buttons["A"].exists)
        XCTAssertFalse(app.buttons["Show Keyboard"].exists)
        videoCard.tap()
        XCTAssertTrue(app.buttons["Show Keyboard"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["A"].exists)
        snapshot("tent-revealed")
    }
}
