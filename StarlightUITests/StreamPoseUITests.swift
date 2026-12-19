import XCTest

private enum StreamRailMetricsForUITests {
    static let width: CGFloat = 68
}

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
        let raw = app.windows.firstMatch.screenshot().image
        let image = uprightImage(raw) ?? raw
        try? image.pngData()?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("verify-pose-\(name).png"))
    }

    private func uprightImage(_ raw: UIImage) -> UIImage? {
        guard let cg = raw.cgImage else { return nil }
        let frame = window
        let target = frame.width / frame.height
        let corners = [
            CGPoint(x: max(video.minX, 0) + 8, y: max(video.minY, 0) + 8),
            CGPoint(x: min(video.maxX, frame.width - 80) - 8, y: min(video.maxY, frame.height) - 8)
        ]
        for turns in 0..<4 {
            guard let turned = rotate(cg, clockwiseQuarterTurns: turns) else { continue }
            let aspect = CGFloat(turned.width) / CGFloat(turned.height)
            guard abs(aspect - target) < 0.05 else { continue }
            let scale = CGFloat(turned.width) / frame.width
            guard let start = pixel(turned, at: CGPoint(x: corners[0].x * scale, y: corners[0].y * scale)),
                  let end = pixel(turned, at: CGPoint(x: corners[1].x * scale, y: corners[1].y * scale)) else { continue }
            if start.r + start.g + start.b > 60, end.r + end.g + end.b > 60, start.g - start.r < end.g - end.r - 40 {
                return UIImage(cgImage: turned)
            }
        }
        return nil
    }

    private func rotate(_ image: CGImage, clockwiseQuarterTurns turns: Int) -> CGImage? {
        let width = image.width
        let height = image.height
        let swapped = turns % 2 == 1
        let outWidth = swapped ? height : width
        let outHeight = swapped ? width : height
        guard let context = CGContext(
            data: nil,
            width: outWidth,
            height: outHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.translateBy(x: CGFloat(outWidth) / 2, y: CGFloat(outHeight) / 2)
        context.rotate(by: -CGFloat(turns) * .pi / 2)
        context.draw(image, in: CGRect(x: -CGFloat(width) / 2, y: -CGFloat(height) / 2, width: CGFloat(width), height: CGFloat(height)))
        return context.makeImage()
    }

    private func pixel(_ image: CGImage, at point: CGPoint) -> (r: Int, g: Int, b: Int)? {
        let x = min(max(Int(point.x), 0), image.width - 1)
        let y = min(max(Int(point.y), 0), image.height - 1)
        guard let one = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return nil }
        var bytes = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &bytes,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Int(bytes[0]), Int(bytes[1]), Int(bytes[2]))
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
        XCTAssertGreaterThan(app.buttons["A"].frame.minX, window.width - column - StreamRailMetricsForUITests.width)
        XCTAssertGreaterThan(app.buttons["R1"].frame.minX, window.width - column - StreamRailMetricsForUITests.width)
        XCTAssertGreaterThan(app.buttons["Left"].frame.minX, -1)
        XCTAssertFalse(app.buttons["A"].frame.intersects(app.buttons["Show Keyboard"].frame))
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
