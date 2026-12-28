import XCTest

@MainActor
final class SettingsBitrateUITests: XCTestCase {
    private var app: XCUIApplication!
    private var prefix: String { XCUIDevice.shared.hinge == nil ? "" : "outer-" }

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
        if let hinge = XCUIDevice.shared.hinge {
            hinge.angle = .pi
            RunLoop.current.run(until: Date().addingTimeInterval(2))
        }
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

    private var bitrateValue: XCUIElement { app.staticTexts["\(prefix)bitrate-value"] }

    private func reveal(_ element: XCUIElement) {
        var swipes = 0
        let list = app.collectionViews.firstMatch
        while !element.isHittable && swipes < 8 {
            list.swipeUp()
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
        XCTAssertFalse(app.buttons["\(prefix)bitrate-reset"].exists)
    }

    func testResetGoesBackToTheAutomaticValueAfterADrag() {
        openSettings()
        let slider = app.sliders["\(prefix)bitrate-slider"]
        reveal(slider)
        let automatic = bitrateValue.label
        XCTAssertTrue(automatic.hasPrefix("Auto, "), automatic)

        slider.adjust(toNormalizedSliderPosition: 0.1)
        XCTAssertFalse(bitrateValue.label.hasPrefix("Auto"), bitrateValue.label)
        let reset = app.buttons["\(prefix)bitrate-reset"]
        XCTAssertTrue(reset.waitForExistence(timeout: 3))

        reset.tap()
        XCTAssertEqual(bitrateValue.label, automatic)
        XCTAssertFalse(app.buttons["\(prefix)bitrate-reset"].exists)
    }

    func testNativeResolutionIsTheWholeWindowInPixels() throws {
        try XCTSkipIf(XCUIDevice.shared.hinge != nil, "the Duo inner window shows its picture area, see the upright native row test")
        openSettings()
        let native = app.buttons["resolution"]
        XCTAssertTrue(native.waitForExistence(timeout: 5))
        XCTAssertEqual(windowPixels(), size(in: native.label, named: "Native"))

        native.tap()
        let safeItem = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Safe Area ('")).firstMatch
        XCTAssertTrue(safeItem.waitForExistence(timeout: 5))
        guard let reported = size(in: native.label, named: "Native"),
              let safe = size(in: safeItem.label, named: "Safe Area") else { return XCTFail("no sizes in the resolution rows") }
        XCTAssertLessThanOrEqual(safe[0], reported[0])
        XCTAssertLessThanOrEqual(safe[1], reported[1])
        XCTAssertTrue(safe[0] < reported[0] || safe[1] < reported[1], "safe area equals native, insets were not subtracted")
    }

    private func turnTheInnerWindowUpright() {
        let frame = app.windows.firstMatch.frame
        guard frame.width > frame.height else { return }
        XCUIDevice.shared.orientation = .landscapeRight
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        app.terminate()
        app.launch()
    }

    func testEachScreenGroupShowsItsOwnNativeSize() throws {
        try XCTSkipIf(XCUIDevice.shared.hinge == nil, "needs the iPhone Duo simulator")
        let hinge = try XCTUnwrap(XCUIDevice.shared.hinge)
        hinge.angle = 0
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        let outerWindow = windowPixels()
        hinge.angle = .pi
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        turnTheInnerWindowUpright()
        let innerWindow = windowPixels()
        XCTAssertNotEqual(outerWindow, innerWindow)

        openSettings()
        let outer = app.buttons["outer-resolution"]
        let inner = app.buttons["inner-resolution"]
        XCTAssertTrue(outer.waitForExistence(timeout: 5))
        reveal(inner)
        XCTAssertTrue(app.staticTexts["Outer Screen"].exists || app.staticTexts["OUTER SCREEN"].exists)
        XCTAssertTrue(app.staticTexts["Inner Screen"].exists || app.staticTexts["INNER SCREEN"].exists)

        XCTAssertEqual(size(in: outer.label, named: "Native"), outerWindow, outer.label)
        XCTAssertEqual(size(in: outer.label, named: "Native"), [2032, 1392], outer.label)
        XCTAssertEqual(size(in: inner.label, named: "Native"), [1904, 1376], inner.label)
        XCTAssertNotEqual(size(in: inner.label, named: "Native"), innerWindow, inner.label)
    }

    func testTheInnerNativeRowIsThePictureAreaWhileTheInnerWindowIsUpright() throws {
        try XCTSkipIf(XCUIDevice.shared.hinge == nil, "needs the iPhone Duo simulator")
        turnTheInnerWindowUpright()
        openSettings()
        let window = app.windows.firstMatch.frame
        XCTAssertLessThan(window.width, window.height, "the inner window is not upright")
        let inner = app.buttons["inner-resolution"]
        reveal(inner)
        XCTAssertEqual(size(in: inner.label, named: "Native"), [1904, 1376], inner.label)

        inner.tap()
        let safeItem = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Safe Area'")).firstMatch
        XCTAssertTrue(safeItem.waitForExistence(timeout: 5))
        XCTAssertEqual(size(in: safeItem.label, named: "Safe Area"), [2752, 1904], safeItem.label)
    }

    func testTheOtherScreenShowsItsSafeAreaSizeAfterAFullCloseAndAFoldedLaunch() throws {
        try XCTSkipIf(XCUIDevice.shared.hinge == nil, "needs the iPhone Duo simulator")
        let hinge = try XCTUnwrap(XCUIDevice.shared.hinge)
        app.terminate()
        hinge.angle = 0
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        app.launch()
        RunLoop.current.run(until: Date().addingTimeInterval(3))

        openSettings()
        let inner = app.buttons["inner-resolution"]
        reveal(inner)
        XCTAssertEqual(size(in: inner.label, named: "Native"), [2848, 2000], inner.label)

        inner.tap()
        let safeItem = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Safe Area'")).firstMatch
        XCTAssertTrue(safeItem.waitForExistence(timeout: 5))
        XCTAssertEqual(size(in: safeItem.label, named: "Safe Area"), [2752, 1904], safeItem.label)
    }

    func testTheOuterSafeAreaRowIsThePictureAboveTheRailBar() throws {
        try XCTSkipIf(XCUIDevice.shared.hinge == nil, "needs the iPhone Duo simulator")
        openSettings()
        let outer = app.buttons["outer-resolution"]
        XCTAssertTrue(outer.waitForExistence(timeout: 5))
        outer.tap()
        let safeItem = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Safe Area'")).firstMatch
        XCTAssertTrue(safeItem.waitForExistence(timeout: 5))
        XCTAssertEqual(size(in: safeItem.label, named: "Safe Area"), [2032, 1176], safeItem.label)
    }

    func testSingleScreenPhoneKeepsOneVideoGroup() throws {
        try XCTSkipIf(XCUIDevice.shared.hinge != nil, "single-screen simulators only")
        openSettings()
        XCTAssertTrue(app.buttons["resolution"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["outer-resolution"].exists)
        XCTAssertFalse(app.buttons["inner-resolution"].exists)
        XCTAssertFalse(app.staticTexts["Outer Screen"].exists || app.staticTexts["OUTER SCREEN"].exists)
    }

    func testRailSettingPersistsAcrossSettingsReopen() {
        openSettings()
        let picker = app.buttons["rail-mode"]
        reveal(picker)
        XCTAssertTrue(picker.label.contains("Auto-hide"), picker.label)

        picker.tap()
        let always = app.buttons["Always"].firstMatch
        XCTAssertTrue(always.waitForExistence(timeout: 3))
        always.tap()
        closeSettings()

        openSettings()
        reveal(picker)
        XCTAssertTrue(picker.label.contains("Always"), picker.label)

        picker.tap()
        let off = app.buttons["Off"].firstMatch
        XCTAssertTrue(off.waitForExistence(timeout: 3))
        off.tap()
        closeSettings()

        openSettings()
        reveal(picker)
        XCTAssertTrue(picker.label.contains("Off"), picker.label)

        picker.tap()
        let autoHide = app.buttons["Auto-hide"].firstMatch
        XCTAssertTrue(autoHide.waitForExistence(timeout: 3))
        autoHide.tap()
        closeSettings()

        openSettings()
        reveal(picker)
        XCTAssertTrue(picker.label.contains("Auto-hide"), picker.label)
    }

    private func windowPixels() -> [Int] {
        let scale = UIScreen.main.scale
        let window = app.windows.firstMatch.frame
        let longSide = Int((max(window.width, window.height) * scale).rounded()) & ~7
        let shortSide = Int((min(window.width, window.height) * scale).rounded()) & ~7
        return [longSide, shortSide]
    }

    private func size(in label: String, named name: String) -> [Int]? {
        guard let pattern = try? NSRegularExpression(pattern: "\(name) \\(([\\d,]+)×([\\d,]+)"),
              let match = pattern.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)),
              let first = Range(match.range(at: 1), in: label),
              let second = Range(match.range(at: 2), in: label),
              let width = Int(label[first].replacingOccurrences(of: ",", with: "")),
              let height = Int(label[second].replacingOccurrences(of: ",", with: ""))
        else { return nil }
        return [width, height]
    }
}
