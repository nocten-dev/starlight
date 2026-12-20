import XCTest

@MainActor
final class StreamPoseUITests: PoseUITestCase {
    private func enter(angle: CGFloat, portrait: Bool) throws {
        try enter(angle: angle, portrait: portrait, ready: videoCard)
    }

    private var videoCard: XCUIElement { app.descendants(matching: .any)["demo-video"].firstMatch }
    private var video: CGRect { videoCard.frame }

    func testUprightPutsVideoInTopHalfAndGamepadBelow() throws {
        try enter(angle: .pi, portrait: true)
        snapshot("upright")
        XCTAssertLessThan(window.width, window.height)
        XCTAssertLessThanOrEqual(video.maxY, window.midY + 1)
        XCTAssertTrue(app.buttons["A"].exists)
        XCTAssertGreaterThan(app.buttons["A"].frame.minY, window.midY)
        let keyboard = app.buttons["Show Keyboard"].frame
        let disconnect = app.buttons["Disconnect"].frame
        XCTAssertGreaterThanOrEqual(keyboard.minY, video.maxY)
        XCTAssertLessThanOrEqual(disconnect.maxY, window.midY + 1)
        XCTAssertGreaterThan(disconnect.minX, keyboard.minX)
        XCTAssertEqual(keyboard.midY, disconnect.midY, accuracy: 1)
        XCTAssertEqual((keyboard.minX + disconnect.maxX) / 2, window.midX, accuracy: 2)
    }

    func testUprightInnerPortraitWith2752x1904KeepsRailOffVideo() throws {
        app.launchArguments += ["-demo-aspect", "2752:1904"]
        try enter(angle: .pi, portrait: true)
        snapshot("upright-2752x1904")
        XCTAssertLessThan(window.width, window.height)

        let keyboard = app.buttons["Show Keyboard"].frame
        let disconnect = app.buttons["Disconnect"].frame
        let rail = keyboard.union(disconnect)
        XCTAssertFalse(rail.intersects(video), "rail \(rail) covered video \(video)")
        XCTAssertGreaterThanOrEqual(rail.minY, video.maxY - 1)
        XCTAssertEqual(keyboard.midY, disconnect.midY, accuracy: 1)

        let l1 = app.buttons["L1"].frame
        let r1 = app.buttons["R1"].frame
        XCTAssertFalse(rail.intersects(l1), "rail \(rail) covered L1 \(l1)")
        XCTAssertFalse(rail.intersects(r1), "rail \(rail) covered R1 \(r1)")
    }

    func testLaptopPutsVideoOnRaisedHalfAndDeckBelow() throws {
        try enter(angle: 1.8, portrait: true)
        snapshot("laptop")
        XCTAssertLessThan(window.width, window.height)
        XCTAssertLessThanOrEqual(video.maxY, window.midY)
        XCTAssertTrue(app.buttons["A"].exists)
        XCTAssertGreaterThan(app.buttons["A"].frame.minY, window.midY)
    }

    func testLaptopRailButtonsSwitchTheDeckAndTappingAgainGoesBack() throws {
        try enter(angle: 1.8, portrait: true)
        XCTAssertFalse(app.segmentedControls.firstMatch.exists)
        app.buttons["Use Trackpad"].tap()
        XCTAssertTrue(app.staticTexts["Drag to move, tap to click, two fingers to scroll or right click"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["A"].exists)
        snapshot("laptop-trackpad")
        app.buttons["Use Gamepad"].tap()
        XCTAssertTrue(app.buttons["A"].waitForExistence(timeout: 3))
        app.buttons["Show Keyboard"].tap()
        XCTAssertTrue(app.staticTexts["Typing goes to the PC"].waitForExistence(timeout: 3))
        snapshot("laptop-keyboard")
        app.buttons["Hide Keyboard"].tap()
        XCTAssertTrue(app.buttons["A"].waitForExistence(timeout: 3))
    }

    func testBookSpansTheFoldWithPadPiecesAtBothOuterEdges() throws {
        try enter(angle: 1.8, portrait: false)
        snapshot("book")
        XCTAssertGreaterThan(window.width, window.height)
        XCTAssertLessThan(video.minX, window.midX - 30)
        XCTAssertGreaterThan(video.maxX, window.midX + 30)
        XCTAssertGreaterThanOrEqual(video.minX, -1)
        XCTAssertLessThanOrEqual(video.maxX, window.maxX + 1)
        let column = window.width * 0.2
        XCTAssertLessThan(app.buttons["Left"].frame.maxX, column)
        XCTAssertLessThan(app.buttons["L1"].frame.maxX, column)
        XCTAssertGreaterThan(app.buttons["A"].frame.minX, window.width - column - PoseUITestMetrics.railWidth)
        XCTAssertGreaterThan(app.buttons["R1"].frame.minX, window.width - column - PoseUITestMetrics.railWidth)
        XCTAssertGreaterThan(app.buttons["Left"].frame.minX, -1)
        XCTAssertFalse(app.buttons["A"].frame.intersects(app.buttons["Show Keyboard"].frame))
        let keyboard = app.buttons["Show Keyboard"].frame
        let disconnect = app.buttons["Disconnect"].frame
        XCTAssertGreaterThanOrEqual(keyboard.minY, video.maxY)
        XCTAssertGreaterThan(keyboard.minX, window.midX)
        XCTAssertLessThanOrEqual(disconnect.maxX, window.width - min(176, window.width * 0.185))
    }

    func testFlatLandscapeKeepsControlsOverVideo() throws {
        try enter(angle: .pi, portrait: false)
        snapshot("flat-landscape")
        XCTAssertGreaterThan(window.width, window.height)
        XCTAssertGreaterThan(video.width, window.width * 0.6)
        XCTAssertTrue(app.buttons["A"].exists)
        XCTAssertEqual(app.buttons["Home"].frame.midX, (window.width - PoseUITestMetrics.railWidth) / 2, accuracy: 2)
        XCTAssertLessThanOrEqual(app.buttons["Home"].frame.maxY, window.maxY - 24)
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

    func testRailOffShowsNoRailAndGivesSpaceBackToVideo() throws {
        app.launchArguments += ["-demo-rail", "off"]
        try enter(angle: 0, portrait: false)
        XCTAssertFalse(app.buttons["Show Keyboard"].exists)
        XCTAssertFalse(app.buttons["Disconnect"].exists)
        XCTAssertGreaterThanOrEqual(video.width, window.width - 1)

        let hinge = try XCTUnwrap(XCUIDevice.shared.hinge)
        hinge.angle = 0.5
        settle(2)
        videoCard.tap()
        settle(1)
        XCTAssertFalse(app.buttons["Show Keyboard"].exists)
        XCTAssertFalse(app.buttons["Disconnect"].exists)
    }

    func testRailAlwaysStaysVisibleAfterAutoHideDelay() throws {
        app.launchArguments += ["-demo-rail", "always"]
        try enter(angle: 0.5, portrait: false)
        XCTAssertTrue(app.buttons["Show Keyboard"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Disconnect"].exists)
        settle(5)
        XCTAssertTrue(app.buttons["Show Keyboard"].exists)
        XCTAssertTrue(app.buttons["Disconnect"].exists)
    }
}
