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

    private let cornerRadius: CGFloat = 55

    // fit the screen only keeps the picture off the curved corners of the panel, so each corner of the
    // picture has to sit inside the rounded window shape
    private func assertPictureClearsTheCorners(_ picture: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        let r = cornerRadius
        let w = window
        let corners: [(String, CGFloat, CGFloat)] = [
            ("top left", r - (picture.minX - w.minX), r - (picture.minY - w.minY)),
            ("top right", picture.maxX - (w.maxX - r), r - (picture.minY - w.minY)),
            ("bottom left", r - (picture.minX - w.minX), picture.maxY - (w.maxY - r)),
            ("bottom right", picture.maxX - (w.maxX - r), picture.maxY - (w.maxY - r)),
        ]
        for (name, dx, dy) in corners {
            let x = max(0, dx), y = max(0, dy)
            XCTAssertLessThanOrEqual(x * x + y * y, (r + 1) * (r + 1), "picture \(picture) reaches the \(name) corner", file: file, line: line)
        }
    }

    func testUprightInnerPictureStaysOutOfTheCornersForASixteenByNineStream() throws {
        app.launchArguments += ["-demo-shape", "fit"]
        try enter(angle: .pi, portrait: true)
        snapshot("upright-inner-16x9")
        XCTAssertLessThan(window.width, window.height)
        assertPictureClearsTheCorners(video)
        XCTAssertLessThanOrEqual(video.maxY, window.midY + 1)
        XCTAssertGreaterThan(video.width, window.width * 0.9)
    }

    func testUprightInnerPictureFillsTheTopHalfForAStreamThatMatchesTheArea() throws {
        app.launchArguments += ["-demo-shape", "fit"]
        app.launchArguments += ["-demo-aspect", "1904:1376"]
        try enter(angle: .pi, portrait: true)
        snapshot("upright-inner-matching")
        assertPictureClearsTheCorners(video)
        let area = CGRect(x: window.minX, y: window.minY + cornerRadius, width: window.width, height: window.midY - window.minY - cornerRadius)
        XCTAssertEqual(video.maxY, area.maxY, accuracy: 2, "picture \(video) stops short of the middle \(window.midY)")
        XCTAssertEqual(video.minY, area.minY, accuracy: 1.5, "picture \(video) does not start under the curved corners")
        XCTAssertEqual(video.midX, window.midX, accuracy: 1.5)

        let keyboard = app.buttons["Show Keyboard"].frame
        let disconnect = app.buttons["Disconnect"].frame
        let rail = keyboard.union(disconnect)
        XCTAssertFalse(rail.intersects(video), "rail \(rail) covered video \(video)")
        XCTAssertFalse(rail.intersects(app.buttons["L1"].frame))
        XCTAssertFalse(rail.intersects(app.buttons["R1"].frame))
    }

    func testLaptopInnerPictureStaysOutOfTheCornersOnTheRaisedHalf() throws {
        app.launchArguments += ["-demo-shape", "fit"]
        try enter(angle: 1.8, portrait: true)
        snapshot("laptop-inner-16x9")
        assertPictureClearsTheCorners(video)
        XCTAssertLessThanOrEqual(video.maxY, window.midY)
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
        // the pad stays clear of the floating rail's column, so its middle sits up to half a rail left of the picture's
        XCTAssertEqual(app.buttons["Home"].frame.midX, video.midX, accuracy: PoseUITestMetrics.railWidth / 2 + 2)
        XCTAssertLessThanOrEqual(app.buttons["Home"].frame.maxY, window.maxY - 24)
    }

    func testFlatInnerLandscapePictureStaysOutOfTheCornersNextToTheRailStrip() throws {
        app.launchArguments += ["-demo-shape", "fit"]
        app.launchArguments += ["-demo-rail", "always"]
        try enter(angle: .pi, portrait: false)
        snapshot("flat-landscape-inner")
        XCTAssertGreaterThan(window.width, window.height)
        assertPictureClearsTheCorners(video)
        XCTAssertLessThanOrEqual(video.maxX, window.maxX - PoseUITestMetrics.railWidth + 1)
        let rail = app.buttons["Show Keyboard"].frame.union(app.buttons["Disconnect"].frame)
        XCTAssertFalse(rail.intersects(video), "rail \(rail) covered video \(video)")
    }

    func testFlatInnerLandscapeWithTheRailOffKeepsAllFourCornersClear() throws {
        app.launchArguments += ["-demo-shape", "fit"]
        app.launchArguments += ["-demo-rail", "off"]
        try enter(angle: .pi, portrait: false)
        assertPictureClearsTheCorners(video)
    }

    func testTheLeftEdgeSwipeStillLeavesTheStreamFromTheInsetFlatInnerPicture() throws {
        try enter(angle: .pi, portrait: false)
        swipeInFromTheLeftEdge()
        XCTAssertTrue(videoCard.waitForNonExistence(timeout: 5), "the stream is still up after the edge swipe")
    }

    func testTheLeftEdgeSwipeStillLeavesTheStreamFromTheInsetUprightInnerPicture() throws {
        try enter(angle: .pi, portrait: true)
        swipeInFromTheLeftEdge(dy: 0.15)
        XCTAssertTrue(videoCard.waitForNonExistence(timeout: 5), "the stream is still up after the edge swipe")
    }

    func testOuterDisplayKeepsControlsOverVideo() throws {
        try enter(angle: 0, portrait: false)
        snapshot("outer")
        XCTAssertGreaterThan(window.width, window.height)
        XCTAssertTrue(app.buttons["A"].exists)
    }

    private func enterOuterLandscape(_ orientation: UIDeviceOrientation, rail: String = "always") throws {
        app.launchArguments += ["-demo-rail", rail]
        try enter(angle: 0, portrait: false)
        XCUIDevice.shared.orientation = orientation
        settle(3)
        XCTAssertGreaterThan(window.width, window.height)
        XCTAssertTrue(app.buttons["Show Keyboard"].waitForExistence(timeout: 5))
    }

    private var railFrame: CGRect {
        ["Show Keyboard", "Disconnect"].map { app.buttons[$0].frame }.reduce(CGRect.null) { $0.union($1) }
    }

    private let barHeight: CGFloat = 72

    func testOuterBigCornersOnTopPutTheBarOnTopAndTheVideoFillsTheRest() throws {
        app.launchArguments += ["-demo-shape", "fit"]
        try enterOuterLandscape(.landscapeLeft)
        snapshot("outer-bar-top")
        let rail = railFrame
        XCTAssertEqual(video.minX, 0, accuracy: 1, "the picture runs to the left edge")
        XCTAssertEqual(video.width, window.width, accuracy: 1, "the picture runs to the right edge")
        XCTAssertEqual(video.minY, barHeight, accuracy: 1.5, "the picture starts under the bar")
        XCTAssertEqual(video.maxY, window.height, accuracy: 1.5, "the picture runs to the bottom edge")
        XCTAssertGreaterThan(rail.width, rail.height, "the rail lies horizontally")
        XCTAssertGreaterThanOrEqual(rail.minY, 0)
        XCTAssertLessThanOrEqual(rail.maxY, video.minY, "rail \(rail) is not inside the bar above \(video)")
        XCTAssertEqual(rail.midX, window.midX, accuracy: 2, "rail is centered")
        XCTAssertEqual(rail.midY, barHeight / 2, accuracy: 2, "rail is centered in the bar")
        XCTAssertTrue(app.buttons["A"].exists)
        XCTAssertTrue(video.contains(app.buttons["A"].frame), "the pad stays over the picture")
    }

    func testOuterBigCornersOnTheBottomPutTheBarOnTheBottomAndTheVideoFillsTheRest() throws {
        app.launchArguments += ["-demo-shape", "fit"]
        try enterOuterLandscape(.landscapeRight)
        snapshot("outer-bar-bottom")
        let rail = railFrame
        XCTAssertEqual(video.minX, 0, accuracy: 1)
        XCTAssertEqual(video.width, window.width, accuracy: 1)
        XCTAssertEqual(video.minY, 0, accuracy: 1.5, "the picture runs to the top edge")
        XCTAssertEqual(video.maxY, window.height - barHeight, accuracy: 1.5, "the picture ends above the bar")
        XCTAssertGreaterThan(rail.width, rail.height, "the rail lies horizontally")
        XCTAssertGreaterThanOrEqual(rail.minY, video.maxY, "rail \(rail) is not inside the bar below \(video)")
        XCTAssertLessThanOrEqual(rail.maxY, window.height)
        XCTAssertEqual(rail.midX, window.midX, accuracy: 2, "rail is centered")
        XCTAssertEqual(rail.midY, window.height - barHeight / 2, accuracy: 2, "rail is centered in the bar")
        XCTAssertTrue(video.contains(app.buttons["A"].frame), "the pad stays over the picture")
    }

    func testFlatInnerAutoHideRailFloatsOverThePictureAndTucksAwayUntilTheRightEdgeSwipe() throws {
        try enter(angle: .pi, portrait: false)
        XCTAssertGreaterThan(video.maxX, window.maxX - PoseUITestMetrics.railWidth, "the picture still leaves a column for the rail")
        let hide = app.buttons["Hide Rail"]
        XCTAssertTrue(hide.waitForExistence(timeout: 5))
        hide.tap()
        XCTAssertTrue(app.buttons["Disconnect"].waitForNonExistence(timeout: 3), "the rail is still up after Hide Rail")
        XCTAssertTrue(videoCard.exists)
        let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.998, dy: 0.5))
        let end = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
        for _ in 0..<2 {
            start.press(forDuration: 0.1, thenDragTo: end)
            if app.buttons["Disconnect"].waitForExistence(timeout: 3) { break }
        }
        XCTAssertTrue(app.buttons["Disconnect"].exists, "the right edge swipe did not bring the rail back")
        XCTAssertTrue(videoCard.exists, "the swipe left the stream")
    }

    func testUprightKeepsTheRailInItsSpareSpaceWithoutAHideButton() throws {
        try enter(angle: .pi, portrait: true)
        XCTAssertTrue(app.buttons["Disconnect"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Hide Rail"].exists)
    }

    func testAlwaysNeverOffersToHideTheRail() throws {
        app.launchArguments += ["-demo-rail", "always"]
        try enter(angle: .pi, portrait: false)
        XCTAssertTrue(app.buttons["Disconnect"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Hide Rail"].exists)
    }

    private func swipeInFromTheLeftEdge(dy: CGFloat = 0.5) {
        let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.002, dy: dy))
        let end = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: dy))
        for _ in 0..<2 {
            start.press(forDuration: 0.1, thenDragTo: end)
            if videoCard.waitForNonExistence(timeout: 3) { return }
        }
    }

    func testTheLeftEdgeSwipeStillLeavesTheStreamWithTheBarOnTop() throws {
        try enterOuterLandscape(.landscapeLeft)
        swipeInFromTheLeftEdge()
        XCTAssertTrue(videoCard.waitForNonExistence(timeout: 5), "the stream is still up after the edge swipe")
    }

    func testTheLeftEdgeSwipeStillLeavesTheStreamWithTheBarOnTheBottom() throws {
        try enterOuterLandscape(.landscapeRight)
        swipeInFromTheLeftEdge()
        XCTAssertTrue(videoCard.waitForNonExistence(timeout: 5), "the stream is still up after the edge swipe")
    }

    func testOuterBarStaysEmptyAndTheVideoDoesNotGrowWhenTheRailIsOff() throws {
        app.launchArguments += ["-demo-shape", "fit"]
        app.launchArguments += ["-demo-rail", "off"]
        try enter(angle: 0, portrait: false)
        for (orientation, top) in [(UIDeviceOrientation.landscapeLeft, barHeight), (.landscapeRight, 0)] {
            XCUIDevice.shared.orientation = orientation
            settle(3)
            XCTAssertFalse(app.buttons["Show Keyboard"].exists)
            XCTAssertEqual(video.width, window.width, accuracy: 1)
            XCTAssertEqual(video.minY, top, accuracy: 1.5, "\(orientation.rawValue)")
            XCTAssertEqual(video.height, window.height - barHeight, accuracy: 1.5, "\(orientation.rawValue)")
        }
    }

    func testTentFillsOuterDisplayAndFloatsTheRailUntilItIsTucked() throws {
        try enter(angle: 0.5, portrait: false)
        snapshot("tent")
        XCTAssertGreaterThan(window.width, window.height)
        XCTAssertEqual(video.width, window.width, accuracy: 1, "tent runs edge to edge")
        XCTAssertFalse(app.buttons["A"].exists)
        let hide = app.buttons["Hide Rail"]
        XCTAssertTrue(hide.waitForExistence(timeout: 3), "the rail floats over the tent picture when the stream starts")
        hide.tap()
        XCTAssertTrue(app.buttons["Show Keyboard"].waitForNonExistence(timeout: 3))
        videoCard.tap()
        XCTAssertFalse(app.buttons["Show Keyboard"].waitForExistence(timeout: 1), "a tap on the game brought the rail back")
        snapshot("tent-tucked")
    }

    func testTentOnFitTheScreenLeavesTheBarBlack() throws {
        app.launchArguments += ["-demo-shape", "fit"]
        try enter(angle: 0.5, portrait: false)
        XCTAssertEqual(video.width, window.width, accuracy: 1, "tent runs edge to edge")
        XCTAssertEqual(video.height, window.height - barHeight, accuracy: 1.5, "tent leaves the bar black")
        XCTAssertFalse(app.buttons["A"].exists)
    }

    func testRailOffShowsNoRailAndLeavesTheBarBlack() throws {
        app.launchArguments += ["-demo-shape", "fit"]
        app.launchArguments += ["-demo-rail", "off"]
        try enter(angle: 0, portrait: false)
        XCTAssertFalse(app.buttons["Show Keyboard"].exists)
        XCTAssertFalse(app.buttons["Disconnect"].exists)
        XCTAssertEqual(video.width, window.width, accuracy: 1)
        XCTAssertEqual(video.height, window.height - barHeight, accuracy: 1.5)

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

    func testBookSwitcherShowsStatsAndKeyboardAndPreservesPoseAcrossLaptop() throws {
        try enter(angle: 1.8, portrait: false)
        let statsButton = app.buttons["deck-mode-stats"].firstMatch
        XCTAssertTrue(statsButton.waitForExistence(timeout: 5))
        XCTAssertFalse(statsButton.frame.intersects(video), "book switcher \(statsButton.frame) covered video \(video)")

        statsButton.tap()
        let statsPanel = app.descendants(matching: .any)["deck-stats-panel"].firstMatch
        XCTAssertTrue(statsPanel.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Resolution"].exists)
        XCTAssertTrue(app.staticTexts["IDR Requests"].exists)
        XCTAssertFalse(app.buttons["A"].exists)
        snapshot("job31-book-stats")

        // Rotate to laptop: laptop keeps its own default gamepad while book remembers stats.
        for orientation in [UIDeviceOrientation.landscapeRight, .portrait, .landscapeLeft] {
            if window.height > window.width { break }
            XCUIDevice.shared.orientation = orientation
            settle(2)
        }
        XCTAssertGreaterThan(window.height, window.width)
        XCTAssertTrue(app.buttons["A"].waitForExistence(timeout: 5))
        app.buttons["deck-mode-stats"].firstMatch.tap()
        XCTAssertTrue(statsPanel.waitForExistence(timeout: 3))
        snapshot("job31-laptop-stats")
        app.buttons["deck-mode-trackpad"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Drag to move, tap to click, two fingers to scroll or right click"].waitForExistence(timeout: 3))

        // Rotate back to book: book automatically restores stats.
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft, .landscapeRight] {
            if window.width > window.height { break }
            XCUIDevice.shared.orientation = orientation
            settle(2)
        }
        XCTAssertGreaterThan(window.width, window.height)
        XCTAssertTrue(statsPanel.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["A"].exists)

        app.buttons["deck-mode-keyboard"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Typing goes to the PC"].waitForExistence(timeout: 3))
        snapshot("job31-book-keyboard")
    }

    func testTentSwitcherShowsStatsAndKeyboardWhenBarIsRevealed() throws {
        app.launchArguments += ["-demo-shape", "fit"]
        app.launchArguments += ["-demo-rail", "always"]
        try enter(angle: 0.5, portrait: false)

        let statsButton = app.buttons["deck-mode-stats"].firstMatch
        XCTAssertTrue(statsButton.waitForExistence(timeout: 5))
        XCTAssertFalse(statsButton.frame.intersects(video), "tent switcher \(statsButton.frame) covered video \(video)")
        XCTAssertFalse(statsButton.frame.intersects(railFrame), "tent switcher \(statsButton.frame) covered rail \(railFrame)")

        statsButton.tap()
        let statsPanel = app.descendants(matching: .any)["deck-stats-panel"].firstMatch
        XCTAssertTrue(statsPanel.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Bitrate"].exists)
        XCTAssertTrue(app.staticTexts["IDR Requests"].exists)
        snapshot("job31-tent-stats")

        app.buttons["deck-mode-keyboard"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Typing goes to the PC"].waitForExistence(timeout: 3))

        app.buttons["deck-mode-none"].firstMatch.tap()
        XCTAssertTrue(statsPanel.waitForNonExistence(timeout: 3))
    }
}
