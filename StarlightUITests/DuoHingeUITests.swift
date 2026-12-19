import XCTest

@MainActor
final class DuoHingeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testAllScreensAcrossDuoHingeAngles() {
        let screens: [(arg: String, expectedElement: String)] = [
            ("host-list", "Desk PC"),
            ("host-detail", "Steam Big Picture"),
            ("add-host", "Add Host"),
            ("settings", "Settings"),
            ("pairing-pin", "Pair Host")
        ]

        // 0 rad (closed / outer), ~120 deg (partially folded), 180 deg (fully open / inner)
        let angles: [CGFloat] = [0.0, .pi * 2.0 / 3.0, .pi]

        for screen in screens {
            let app = XCUIApplication()
            app.launchArguments = ["-ui-screenshot", screen.arg]
            app.launch()

            if let hinge = XCUIDevice.shared.hinge {
                for angle in angles {
                    hinge.angle = angle
                    RunLoop.current.run(until: Date().addingTimeInterval(0.6))
                    let exists = app.staticTexts[screen.expectedElement].waitForExistence(timeout: 3) ||
                        app.navigationBars[screen.expectedElement].waitForExistence(timeout: 2)
                    XCTAssertTrue(exists, "Expected '\(screen.expectedElement)' visible on \(screen.arg) at angle \(angle)")
                }
            } else {
                let exists = app.staticTexts[screen.expectedElement].waitForExistence(timeout: 3) ||
                    app.navigationBars[screen.expectedElement].waitForExistence(timeout: 2)
                XCTAssertTrue(exists, "Expected '\(screen.expectedElement)' visible on \(screen.arg)")
            }

            app.terminate()
        }
    }

    func testSetOuterDisplayPose() {
        if let hinge = XCUIDevice.shared.hinge {
            hinge.angle = 0.0
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        }
    }

    func testSetInnerDisplayPose() {
        if let hinge = XCUIDevice.shared.hinge {
            hinge.angle = .pi
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        }
    }
}
