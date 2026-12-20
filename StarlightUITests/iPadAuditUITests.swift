import XCTest

@MainActor
final class iPadAuditUITests: XCTestCase {
    private var shotDirectory: String? { ProcessInfo.processInfo.environment["IPAD_SHOT_DIR"] }

    func testCaptureStageManagerWindowSizes() throws {
        try XCTSkipUnless(shotDirectory != nil, "set IPAD_SHOT_DIR to capture iPad Stage Manager shots")
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        guard let dir = shotDirectory else { return }

        XCUIDevice.shared.orientation = .landscapeLeft
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))

        let screens = ["host-list", "stream", "host-detail", "settings", "pairing-pin"]

        for screen in screens {
            let app = XCUIApplication()
            app.launchArguments = ["-ui-screenshot", screen]
            app.launch()
            RunLoop.current.run(until: Date().addingTimeInterval(1.8))

            let win = app.windows.firstMatch
            if win.frame.width > 700 {
                let start = win.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.99))
                let end = win.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.88))
                start.press(forDuration: 0.2, thenDragTo: end)
                RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            }

            let shot = XCUIScreen.main.screenshot().image
            let url = URL(fileURLWithPath: dir).appendingPathComponent("stage-\(screen).png")
            try? shot.pngData()?.write(to: url)
            app.terminate()
        }
    }
}
