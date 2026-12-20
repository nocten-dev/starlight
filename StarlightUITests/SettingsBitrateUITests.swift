import XCTest

@MainActor
final class SettingsBitrateUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    private func openSettings() {
        let button = app.buttons["Settings"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    }

    private func closeSettings() {
        app.buttons["Done"].firstMatch.tap()
        XCTAssertFalse(app.navigationBars["Settings"].waitForExistence(timeout: 2))
    }

    private var bitrateValue: XCUIElement { app.staticTexts["bitrate-value"] }

    private func reveal(_ element: XCUIElement) {
        var swipes = 0
        while !element.isHittable && swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(element.isHittable)
    }

    func testOpeningAndClosingSettingsWithoutTouchingTheSliderLeavesTheBitrateAutomatic() {
        openSettings()
        closeSettings()
        openSettings()
        closeSettings()
        openSettings()
        reveal(bitrateValue)
        XCTAssertTrue(bitrateValue.label.hasPrefix("Auto, "), bitrateValue.label)
        XCTAssertFalse(app.buttons["Reset to Automatic"].exists)
    }

    func testResetGoesBackToTheAutomaticValueAfterADrag() {
        openSettings()
        let slider = app.sliders["Video bitrate"]
        reveal(slider)
        let automatic = bitrateValue.label
        XCTAssertTrue(automatic.hasPrefix("Auto, "), automatic)

        slider.adjust(toNormalizedSliderPosition: 0.1)
        XCTAssertFalse(bitrateValue.label.hasPrefix("Auto"), bitrateValue.label)
        let reset = app.buttons["Reset to Automatic"]
        XCTAssertTrue(reset.waitForExistence(timeout: 3))

        reset.tap()
        XCTAssertEqual(bitrateValue.label, automatic)
        XCTAssertFalse(app.buttons["Reset to Automatic"].exists)
    }

    func testNativeResolutionIsTheWholeWindowInPixels() {
        openSettings()
        let native = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Native ('")).firstMatch
        XCTAssertTrue(native.waitForExistence(timeout: 5))
        guard let reported = size(in: native.label, named: "Native") else { return XCTFail("no Native size in \(native.label)") }

        let scale = UIScreen.main.scale
        let window = app.windows.firstMatch.frame
        let longSide = Int((max(window.width, window.height) * scale).rounded()) & ~1
        let shortSide = Int((min(window.width, window.height) * scale).rounded()) & ~1
        XCTAssertEqual(reported.0, longSide)
        XCTAssertEqual(reported.1, shortSide)

        native.tap()
        let safeItem = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Safe Area ('")).firstMatch
        XCTAssertTrue(safeItem.waitForExistence(timeout: 5))
        guard let safe = size(in: safeItem.label, named: "Safe Area") else { return XCTFail("no Safe Area size in \(safeItem.label)") }
        XCTAssertLessThanOrEqual(safe.0, reported.0)
        XCTAssertLessThanOrEqual(safe.1, reported.1)
        XCTAssertTrue(safe.0 < reported.0 || safe.1 < reported.1, "safe area equals native, insets were not subtracted")
        XCTAssertGreaterThanOrEqual(safe.0, reported.0 - Int(120 * scale))
    }

    private func size(in label: String, named name: String) -> (Int, Int)? {
        guard let pattern = try? NSRegularExpression(pattern: "\(name) \\(([\\d,]+)×([\\d,]+)\\)"),
              let match = pattern.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)),
              let first = Range(match.range(at: 1), in: label),
              let second = Range(match.range(at: 2), in: label),
              let width = Int(label[first].replacingOccurrences(of: ",", with: "")),
              let height = Int(label[second].replacingOccurrences(of: ",", with: ""))
        else { return nil }
        return (width, height)
    }
}
