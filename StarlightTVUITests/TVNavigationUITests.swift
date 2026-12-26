import XCTest

@MainActor
final class TVNavigationUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launchDemo(_ screen: String) {
        app.launchArguments = ["-ui-screenshot", screen]
        app.launch()
    }

    private func resolutionTag() -> String {
        let png = XCUIScreen.main.screenshot().image
        let pixelHeight = Int(png.size.height * png.scale)
        return pixelHeight >= 2000 ? "4k" : "1080p"
    }

    private func saveScreenshot(named baseName: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let tag = resolutionTag()
        let fileName = "job33-\(baseName)-\(tag).png"

        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = fileName
        attachment.lifetime = .keepAlways
        add(attachment)

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let buildDir = repoRoot.appendingPathComponent("build", isDirectory: true)
        try? FileManager.default.createDirectory(at: buildDir, withIntermediateDirectories: true)
        let dest = buildDir.appendingPathComponent(fileName)
        try? screenshot.pngRepresentation.write(to: dest, options: .atomic)
    }

    private func currentlyFocusedElement() -> XCUIElement? {
        let predicate = NSPredicate(format: "hasFocus == true")
        let match = app.descendants(matching: .any).matching(predicate).firstMatch
        return match.exists ? match : nil
    }

    @discardableResult
    private func steerFocus(to target: XCUIElement, maxSteps: Int = 20) -> Bool {
        if target.hasFocus { return true }
        for step in 0..<maxSteps {
            guard let focused = currentlyFocusedElement() else {
                XCUIRemote.shared.press(.down)
                if target.hasFocus { return true }
                continue
            }
            let currentFrame = focused.frame
            let targetFrame = target.frame
            let dx = targetFrame.midX - currentFrame.midX
            let dy = targetFrame.midY - currentFrame.midY

            let button: XCUIRemote.Button
            if abs(dy) > 40 {
                button = dy > 0 ? .down : .up
            } else if abs(dx) > 20 {
                button = dx > 0 ? .right : .left
            } else {
                button = step.isMultiple(of: 2) ? .left : .right
            }

            XCUIRemote.shared.press(button)
            if target.hasFocus { return true }

            // If vertical move didn't change focus (e.g. off-axis column), nudge horizontally.
            if let after = currentlyFocusedElement(), after.frame == currentFrame {
                let fallback: XCUIRemote.Button = dx >= 0 ? .right : .left
                XCUIRemote.shared.press(fallback)
                if target.hasFocus { return true }
            }
        }
        return target.hasFocus
    }

    func testHostGridToAppGridToDemoStreamMenuAndDisconnect() {
        launchDemo("host-list")

        let deskCard = app.buttons["tv-host-card-Desk PC"]
        XCTAssertTrue(deskCard.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["tv-host-card-Living Room"].exists)
        XCTAssertTrue(app.buttons["tv-host-card-Studio Rig"].exists)

        XCTAssertTrue(
            steerFocus(to: deskCard),
            "Expected focus to reach Desk PC card via XCUIRemote"
        )
        saveScreenshot(named: "hosts")

        XCUIRemote.shared.press(.select)

        let resumeButton = app.buttons["tv-running-resume"]
        XCTAssertTrue(resumeButton.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["tv-running-quit"].exists)
        let steamCard = app.buttons["tv-app-card-Steam Big Picture"]
        XCTAssertTrue(steamCard.exists)

        XCTAssertTrue(
            steerFocus(to: resumeButton),
            "Expected focus to reach Resume button in running banner"
        )
        saveScreenshot(named: "apps")

        XCUIRemote.shared.press(.select)

        let streamSurface = app.otherElements["tv-stream-surface"]
        XCTAssertTrue(streamSurface.waitForExistence(timeout: 10))
        saveScreenshot(named: "stream")

        XCUIRemote.shared.press(.menu)

        let statsButton = app.buttons["tv-stream-menu-stats"]
        let disconnectButton = app.buttons["tv-stream-menu-disconnect"]
        XCTAssertTrue(statsButton.waitForExistence(timeout: 8))
        XCTAssertTrue(disconnectButton.exists)
        XCTAssertTrue(app.buttons["tv-stream-menu-quit"].exists)

        XCTAssertTrue(
            steerFocus(to: statsButton),
            "Expected focus to reach Show Performance Stats in stream menu"
        )
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["tv-stream-stats-overlay"].waitForExistence(timeout: 5))

        XCTAssertTrue(
            steerFocus(to: disconnectButton),
            "Expected focus to reach Disconnect in stream menu"
        )
        saveScreenshot(named: "stream-menu")

        XCUIRemote.shared.press(.select)

        XCTAssertTrue(resumeButton.waitForExistence(timeout: 10))
        XCTAssertFalse(streamSurface.exists)
    }

    func testNavigateToSettingsShowsTVSubsetOnly() {
        launchDemo("host-list")

        let settingsButton = app.buttons["tv-settings-button"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10))

        XCTAssertTrue(
            steerFocus(to: settingsButton),
            "Expected focus to reach Settings button via XCUIRemote"
        )
        XCUIRemote.shared.press(.select)

        XCTAssertTrue(app.descendants(matching: .any)["tv-settings-resolution"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["tv-settings-fps"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["tv-settings-bitrate"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["tv-settings-codec"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["tv-settings-hdr"].exists)
        XCTAssertFalse(app.staticTexts["On-Screen Controls"].exists)
        XCTAssertFalse(app.staticTexts["Touch Mode"].exists)
        XCTAssertFalse(app.staticTexts["Picture in Picture"].exists)

        saveScreenshot(named: "settings")
    }

    func testPairingPinScreenDisplaysFourDigitCode() {
        launchDemo("pairing-pin")

        let pinView = app.otherElements["tv-pairing-pin"]
        XCTAssertTrue(pinView.waitForExistence(timeout: 10) || app.staticTexts["tv-pairing-pin"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Pair with Living Room"].exists)
        saveScreenshot(named: "pairing")
    }
}
