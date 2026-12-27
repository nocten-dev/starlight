import XCTest
@testable import Starlight

final class LibraryControllerNavigationTests: XCTestCase {
    // 7 tiles in 3 columns:
    // 0 1 2
    // 3 4 5
    // 6
    private func move(_ move: LibraryMove, from index: Int) -> Int {
        LibraryGridNavigation.index(after: move, from: index, count: 7, columns: 3)
    }

    func testArrowsMoveAroundTheGridAndStopAtTheEdges() {
        XCTAssertEqual(move(.right, from: 0), 1)
        XCTAssertEqual(move(.right, from: 2), 2)
        XCTAssertEqual(move(.left, from: 3), 3)
        XCTAssertEqual(move(.left, from: 4), 3)
        XCTAssertEqual(move(.down, from: 1), 4)
        XCTAssertEqual(move(.up, from: 4), 1)
        XCTAssertEqual(move(.up, from: 2), 2)
        XCTAssertEqual(move(.right, from: 6), 6)
        XCTAssertEqual(move(.down, from: 6), 6)
    }

    func testDownIntoAShortLastRowLandsOnItsLastTile() {
        XCTAssertEqual(move(.down, from: 3), 6)
        XCTAssertEqual(move(.down, from: 5), 6)
    }

    func testTheFirstPressOnlyShowsTheHighlight() {
        let moved = LibraryGridNavigation.apply(.move(.right), focus: nil, count: 7, columns: 3)
        XCTAssertEqual(moved, .init(focus: 0, launch: nil))

        let pressed = LibraryGridNavigation.apply(.activate, focus: nil, count: 7, columns: 3)
        XCTAssertEqual(pressed, .init(focus: 0, launch: nil))
    }

    func testTheHighlightStartsOnTheRunningApp() {
        let outcome = LibraryGridNavigation.apply(.move(.down), focus: nil, count: 7, columns: 3, startIndex: 4)
        XCTAssertEqual(outcome.focus, 4)
    }

    func testAStartsTheHighlightedAppAndBClearsIt() {
        XCTAssertEqual(
            LibraryGridNavigation.apply(.activate, focus: 5, count: 7, columns: 3),
            .init(focus: 5, launch: 5)
        )
        XCTAssertEqual(
            LibraryGridNavigation.apply(.dismiss, focus: 5, count: 7, columns: 3),
            .init(focus: nil, launch: nil)
        )
    }

    func testAHighlightPastTheEndOfAShrunkenListStartsOver() {
        let outcome = LibraryGridNavigation.apply(.activate, focus: 9, count: 4, columns: 3)
        XCTAssertEqual(outcome, .init(focus: 0, launch: nil))
        XCTAssertEqual(LibraryGridNavigation.apply(.activate, focus: 2, count: 0, columns: 3), .init(focus: nil, launch: nil))
    }

    func testTheDpadWinsOverTheStickAndSmallStickTiltIsIgnored() {
        XCTAssertNil(LibraryPadSnapshot(stickX: 0.3, stickY: -0.2).direction)
        XCTAssertEqual(LibraryPadSnapshot(stickX: 0.9, stickY: 0.6).direction, .right)
        XCTAssertEqual(LibraryPadSnapshot(stickX: -0.2, stickY: -0.8).direction, .down)
        XCTAssertEqual(LibraryPadSnapshot(dpadY: 1, stickX: 1).direction, .up)
    }

    func testHoldingADirectionRepeatsAfterADelay() {
        var interpreter = LibraryInputInterpreter()
        let held = LibraryPadSnapshot(dpadX: 1)
        XCTAssertEqual(interpreter.commands(for: held, at: 0), [.move(.right)])
        XCTAssertEqual(interpreter.commands(for: held, at: 0.2), [])
        XCTAssertEqual(interpreter.commands(for: held, at: 0.41), [.move(.right)])
        XCTAssertEqual(interpreter.commands(for: held, at: 0.45), [])
        XCTAssertEqual(interpreter.commands(for: held, at: 0.54), [.move(.right)])
        XCTAssertEqual(interpreter.commands(for: LibraryPadSnapshot(), at: 0.6), [])
        XCTAssertEqual(interpreter.commands(for: LibraryPadSnapshot(dpadY: -1), at: 0.61), [.move(.down)])
    }

    func testButtonsFireOncePerPress() {
        var interpreter = LibraryInputInterpreter()
        XCTAssertEqual(interpreter.commands(for: LibraryPadSnapshot(), at: 0), [])
        XCTAssertEqual(interpreter.commands(for: LibraryPadSnapshot(confirm: true), at: 0.1), [.activate])
        XCTAssertEqual(interpreter.commands(for: LibraryPadSnapshot(confirm: true), at: 0.2), [])
        XCTAssertEqual(interpreter.commands(for: LibraryPadSnapshot(), at: 0.3), [])
        XCTAssertEqual(interpreter.commands(for: LibraryPadSnapshot(back: true), at: 0.4), [.dismiss])
    }

    func testAButtonHeldWhenTheLibraryComesBackIsNotAPress() {
        var interpreter = LibraryInputInterpreter()
        XCTAssertEqual(interpreter.commands(for: LibraryPadSnapshot(confirm: true), at: 0), [])
        XCTAssertEqual(interpreter.commands(for: LibraryPadSnapshot(confirm: true), at: 0.1), [])
        XCTAssertEqual(interpreter.commands(for: LibraryPadSnapshot(), at: 0.2), [])
        XCTAssertEqual(interpreter.commands(for: LibraryPadSnapshot(confirm: true), at: 0.3), [.activate])
    }

    func testBrowsingIsOnByDefaultAndOlderSavedSettingsKeepItOn() throws {
        XCTAssertTrue(StreamSettings.default.controllerBrowsing)

        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(StreamSettings.default)) as! [String: Any]
        json.removeValue(forKey: "controllerBrowsing")
        let old = try JSONSerialization.data(withJSONObject: json)
        XCTAssertTrue(try JSONDecoder().decode(StreamSettings.self, from: old).controllerBrowsing)
    }

    func testTurningBrowsingOffSyncsToOtherDevices() {
        var source = StreamSettings.default
        source.controllerBrowsing = false
        let synced = SyncedSettingsPayload(from: source).applying(to: .default)
        XCTAssertFalse(synced.controllerBrowsing)
    }
}
