import XCTest
@testable import Starlight

final class StreamControlDeckTests: XCTestCase {
    func testDeckDefaultsToGamepadAndListsDeckModes() {
        XCTAssertEqual(StreamDeckMode.allCases, [.none, .gamepad, .trackpad, .stats, .keyboard])
        XCTAssertEqual(StreamDeckPolicy.defaultMode(for: .laptop), .gamepad)
        XCTAssertEqual(StreamDeckPolicy.defaultMode(for: .book), .gamepad)
        XCTAssertEqual(StreamDeckPolicy.defaultMode(for: .tent), .none)
    }

    func testShowingTheKeyboardSwitchesTheDeckToKeyboard() {
        XCTAssertEqual(StreamDeckPolicy.mode(keyboardShown: true, current: .gamepad), .keyboard)
        XCTAssertEqual(StreamDeckPolicy.mode(keyboardShown: true, current: .trackpad), .keyboard)
    }

    func testDismissingTheKeyboardLeavesTheKeyboardTab() {
        XCTAssertEqual(StreamDeckPolicy.mode(keyboardShown: false, current: .keyboard), .gamepad)
        XCTAssertEqual(StreamDeckPolicy.mode(keyboardShown: false, current: .trackpad), .trackpad)
        XCTAssertEqual(StreamDeckPolicy.mode(keyboardShown: false, current: .gamepad), .gamepad)
    }

    func testOnlyTheKeyboardTabWantsTheSoftwareKeyboard() {
        XCTAssertTrue(StreamDeckPolicy.keyboardWanted(for: .keyboard))
        XCTAssertFalse(StreamDeckPolicy.keyboardWanted(for: .gamepad))
        XCTAssertFalse(StreamDeckPolicy.keyboardWanted(for: .trackpad))
    }

    func testTappingTheRailKeyboardOrTrackpadButtonSwitchesAndTappingAgainGoesBack() {
        XCTAssertEqual(StreamDeckPolicy.mode(afterTapping: .keyboard, current: .gamepad), .keyboard)
        XCTAssertEqual(StreamDeckPolicy.mode(afterTapping: .keyboard, current: .keyboard), .gamepad)
        XCTAssertEqual(StreamDeckPolicy.mode(afterTapping: .trackpad, current: .gamepad), .trackpad)
        XCTAssertEqual(StreamDeckPolicy.mode(afterTapping: .trackpad, current: .trackpad), .gamepad)
    }

    func testTappingTheOtherButtonWhileInAModeSwitchesStraightOver() {
        XCTAssertEqual(StreamDeckPolicy.mode(afterTapping: .trackpad, current: .keyboard), .trackpad)
        XCTAssertEqual(StreamDeckPolicy.mode(afterTapping: .keyboard, current: .trackpad), .keyboard)
    }
}
