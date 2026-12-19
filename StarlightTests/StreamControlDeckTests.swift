import XCTest
@testable import Starlight

final class StreamControlDeckTests: XCTestCase {
    func testDeckDefaultsToGamepadAndListsThreeInputs() {
        XCTAssertEqual(StreamDeckMode.allCases, [.gamepad, .trackpad, .keyboard])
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
}
