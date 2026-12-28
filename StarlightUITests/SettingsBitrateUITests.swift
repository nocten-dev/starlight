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
        while !element.isHittable && swipes < 16 {
            list.swipeDown()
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

    func testNativeResolutionIsTheWindowBesideTheRailInPixels() throws {
        try XCTSkipIf(XCUIDevice.shared.hinge != nil, "the Duo inner window shows its picture area, see the upright native row test")
        openSettings()
        let rail = app.buttons["rail-mode"]
        reveal(rail)
        let railLabel = rail.label
        let column = railLabel.contains("Off") ? 0 : railWidth
        closeSettings()

        // the side insets only exist in landscape, which is how a stream runs
        XCUIDevice.shared.orientation = .landscapeLeft
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        openSettings()
        let native = app.buttons["resolution"]
        XCTAssertTrue(native.waitForExistence(timeout: 5))
        XCTAssertEqual(windowPixels(less: column), size(in: native.label, named: "Native"), "\(native.label), \(railLabel)")

        let picture = app.buttons["shape"]
        XCTAssertTrue(picture.waitForExistence(timeout: 5))
        picture.tap()
        let safeItem = fitItem()
        XCTAssertTrue(safeItem.waitForExistence(timeout: 5))
        guard let reported = size(in: native.label, named: "Native"),
              let safe = size(in: safeItem.label, named: "Fit the Screen") else { return XCTFail("no sizes in the picture rows") }
        XCTAssertLessThanOrEqual(safe[0], reported[0])
        XCTAssertLessThanOrEqual(safe[1], reported[1])
        // an ipad has no camera inset, so the two sizes match there
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        XCTAssertTrue(safe[0] < reported[0] || safe[1] < reported[1], "safe area equals native, insets were not subtracted: \(native.label) / \(safeItem.label)")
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
        XCTAssertEqual(size(in: inner.label, named: "Native"), innerFlatWholeScreen, inner.label)
        XCTAssertNotEqual(size(in: inner.label, named: "Native"), innerWindow, inner.label)
    }

    func testTheInnerRowsStayTheFlatSizesWhileTheInnerWindowIsUpright() throws {
        try XCTSkipIf(XCUIDevice.shared.hinge == nil, "needs the iPhone Duo simulator")
        turnTheInnerWindowUpright()
        openSettings()
        let window = app.windows.firstMatch.frame
        XCTAssertLessThan(window.width, window.height, "the inner window is not upright")
        let inner = app.buttons["inner-resolution"]
        reveal(inner)
        XCTAssertEqual(size(in: inner.label, named: "Native"), innerFlatWholeScreen, inner.label)

        let picture = app.buttons["inner-shape"]
        reveal(picture)
        picture.tap()
        let safeItem = fitItem()
        XCTAssertTrue(safeItem.waitForExistence(timeout: 5))
        XCTAssertEqual(size(in: safeItem.label, named: "Fit the Screen"), innerFlatFit, safeItem.label)
    }

    // the rail column sits beside the picture on the flat inner screen, the curved sides give up 55pt each
    private let innerFlatWholeScreen = [2648, 2000]
    private let innerFlatFit = [2480, 2000]

    private func fitItem() -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Fit the Screen ('")).firstMatch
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
        XCTAssertEqual(size(in: inner.label, named: "Native"), innerFlatWholeScreen, inner.label)

        let picture = app.buttons["inner-shape"]
        reveal(picture)
        picture.tap()
        let safeItem = fitItem()
        XCTAssertTrue(safeItem.waitForExistence(timeout: 5))
        XCTAssertEqual(size(in: safeItem.label, named: "Fit the Screen"), innerFlatFit, safeItem.label)
    }

    func testTheOuterSafeAreaRowIsThePictureAboveTheRailBar() throws {
        try XCTSkipIf(XCUIDevice.shared.hinge == nil, "needs the iPhone Duo simulator")
        openSettings()
        let outer = app.buttons["outer-shape"]
        XCTAssertTrue(outer.waitForExistence(timeout: 5))
        outer.tap()
        let safeItem = fitItem()
        XCTAssertTrue(safeItem.waitForExistence(timeout: 5))
        XCTAssertEqual(size(in: safeItem.label, named: "Fit the Screen"), [2032, 1176], safeItem.label)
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
        if !picker.label.contains("Auto-hide") {
            picker.tap()
            app.buttons["Auto-hide"].firstMatch.tap()
            closeSettings()
            openSettings()
            reveal(picker)
        }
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

    // the rail column sits beside the picture in landscape unless the rail is off
    private let railWidth: CGFloat = 68

    private func windowPixels(less column: CGFloat = 0) -> [Int] {
        let scale = UIScreen.main.scale
        let window = app.windows.firstMatch.frame
        let longSide = Int(((max(window.width, window.height) - column) * scale).rounded()) & ~7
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
