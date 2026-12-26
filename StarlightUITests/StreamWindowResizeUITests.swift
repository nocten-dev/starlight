import XCTest

@MainActor
final class StreamWindowResizeUITests: PoseUITestCase {
    private let controls = "window-controls:com.patrickhere.starlight"
    private let grabberInset = CGVector(dx: -13, dy: -14)

    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad && XCUIDevice.shared.hinge == nil, "needs a regular iPad simulator with windowed apps")
    }

    private func turnDevice(to orientation: UIDeviceOrientation) {
        guard XCUIDevice.shared.orientation != orientation else { return }
        XCUIDevice.shared.orientation = orientation
        settle(2)
    }

    private var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }
    private var screenSize: CGSize { UIScreen.main.bounds.size }
    private var videoCard: XCUIElement { app.descendants(matching: .any)["demo-video"].firstMatch }

    private var isMaximized: Bool {
        let frame = app.windows.firstMatch.frame
        return frame.width >= screenSize.width - 1 && frame.height >= screenSize.height - 1
    }

    private func launch(_ arguments: [String]) {
        if app.state != .notRunning { app.terminate() }
        app.launchArguments = arguments
        app.launch()
        settle(2)
    }

    private func maximizeWindow() {
        launch(["-ui-screenshot", "host-list"])
        guard !isMaximized else { return }
        let button = springboard.buttons[controls]
        guard button.waitForExistence(timeout: 5) else { return XCTFail("no window controls to maximize the window with") }
        button.tap()
        let zoom = springboard.buttons["Zoom-button"]
        guard zoom.waitForExistence(timeout: 5) else { return XCTFail("no zoom button in the window controls") }
        zoom.tap()
        settle(2)
        XCTAssertTrue(isMaximized, "could not give the window back its full size, later iPad runs will start small")
    }

    @discardableResult
    private func dragGrabber(by delta: CGVector) -> CGRect {
        let corner = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(grabberInset)
        corner.press(forDuration: 0.2, thenDragTo: corner.withOffset(delta), withVelocity: .slow, thenHoldForDuration: 0.5)
        settle(2)
        return app.windows.firstMatch.frame
    }

    private func floatTheWindow() -> CGRect {
        maximizeWindow()
        let frame = dragGrabber(by: CGVector(dx: -250, dy: -400))
        XCTAssertFalse(isMaximized, "dragging the corner did not shrink the window")
        XCTAssertGreaterThan(frame.width, 200)
        return frame
    }

    private func landscapePixels(of window: CGRect) -> CGSize {
        let scale = UIScreen.main.scale
        let long = max(window.width, window.height) * scale
        let short = min(window.width, window.height) * scale
        return CGSize(width: max(640, Int(long) & ~7), height: max(360, Int(short) & ~7))
    }

    private func startStream(in window: CGRect) {
        let size = landscapePixels(of: window)
        settle(3)
        launch(["-ui-screenshot", "stream", "-demo-aspect", "\(Int(size.width)):\(Int(size.height))", "-demo-rail", "always"])
        XCTAssertTrue(videoCard.waitForExistence(timeout: 15), "the demo stream did not start")
        XCTAssertEqual(app.windows.firstMatch.frame.size, window.size, "the window did not keep its size across the relaunch")
        settle(1)
    }

    private func restartItemShown(expected: Bool) -> Bool {
        let disconnect = app.buttons["Disconnect"]
        guard disconnect.waitForExistence(timeout: 3) else {
            XCTFail("no Disconnect button to open the menu from")
            return false
        }
        disconnect.press(forDuration: 1.2)
        let shown = app.buttons["Restart at This Size"].waitForExistence(timeout: expected ? 3 : 1.5)
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        settle(1)
        XCTAssertTrue(videoCard.exists, "dismissing the menu left the stream")
        return shown
    }

    private func sentPixels() -> CGSize? {
        let state = app.descendants(matching: .any)["audit-state"].firstMatch.value as? String
        guard let token = state?.split(separator: " ").first(where: { $0.hasPrefix("sent=") }) else { return nil }
        let parts = token.dropFirst("sent=".count).split(separator: "x").compactMap { Double($0) }
        return parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : nil
    }

    private func shapeRatio(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let x = landscapePixels(of: a)
        let y = landscapePixels(of: b)
        let one = x.width / x.height
        let two = y.width / y.height
        return min(one, two) / max(one, two)
    }

    private func assertSentSizeFollows(_ window: CGRect) {
        guard let sent = sentPixels() else { return XCTFail("no sent size in the audit state") }
        let message = "the size a restart would ask for is not the new window's"
        XCTAssertEqual(sent.width, window.width * UIScreen.main.scale, accuracy: 2, message)
        XCTAssertEqual(sent.height, window.height * UIScreen.main.scale, accuracy: 2, message)
    }

    func testResizingTheWindowMidStreamOffersARestartOnlyWhenTheShapeChanges() {
        turnDevice(to: .portrait)
        defer { maximizeWindow() }
        let start = floatTheWindow()
        XCTAssertGreaterThan(start.height, start.width, "the window is not portrait: \(start)")
        startStream(in: start)
        XCTAssertFalse(restartItemShown(expected: false), "a stream that fits its window offers a restart")

        let grown = dragGrabber(by: CGVector(dx: 60, dy: 85))
        XCTAssertNotEqual(grown.size, start.size, "the drag did not change the window")
        let keptRatio = shapeRatio(start, grown)
        XCTAssertGreaterThan(keptRatio, 0.96, "the window went from \(start) to \(grown), the shape changed too much for this step")
        assertSentSizeFollows(grown)
        XCTAssertFalse(restartItemShown(expected: false), "the window went from \(start) to \(grown) (shape ratio \(keptRatio)) and the menu offers a restart")

        let reshaped = dragGrabber(by: CGVector(dx: 0, dy: -150))
        let changedRatio = shapeRatio(start, reshaped)
        XCTAssertLessThan(changedRatio, 0.93, "the window went from \(grown) to \(reshaped), the shape barely changed")
        assertSentSizeFollows(reshaped)
        XCTAssertTrue(restartItemShown(expected: true), "the window went from \(start) to \(reshaped) (shape ratio \(changedRatio)) and the menu has no Restart at This Size")
    }
}
