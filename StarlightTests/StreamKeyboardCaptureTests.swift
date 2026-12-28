import XCTest
@testable import Starlight

final class StreamKeyboardCaptureTests: XCTestCase {
    private func pressCombo(_ capture: inout StreamKeyboardCapture, order: [ReleaseChordKey] = [.control, .option, .shift]) -> [StreamKeyboardCapture.Action] {
        order.map { capture.key(chord: $0, pressed: true) }
    }

    private func liftCombo(_ capture: inout StreamKeyboardCapture) {
        for key in ReleaseChordKey.allCases { _ = capture.key(chord: key, pressed: false) }
    }

    func testEveryKeyGoesToTheHostUntilTheComboIsComplete() {
        var capture = StreamKeyboardCapture()
        XCTAssertTrue(capture.isCaptured)
        XCTAssertEqual(capture.key(chord: nil, pressed: true), .forward)
        XCTAssertEqual(capture.key(chord: .control, pressed: true), .forward)
        XCTAssertEqual(capture.key(chord: .option, pressed: true), .forward)
        XCTAssertTrue(capture.isCaptured)
    }

    func testTheLastComboKeyReleasesInputWhateverTheOrder() {
        for order in [[ReleaseChordKey.control, .option, .shift], [.shift, .option, .control], [.option, .shift, .control]] {
            var capture = StreamKeyboardCapture()
            XCTAssertEqual(pressCombo(&capture, order: order).last, .release, "\(order)")
            XCTAssertFalse(capture.isCaptured)
        }
    }

    func testKeysAreDroppedWhileReleased() {
        var capture = StreamKeyboardCapture()
        _ = pressCombo(&capture)
        liftCombo(&capture)
        XCTAssertEqual(capture.key(chord: nil, pressed: true), .drop)
        XCTAssertEqual(capture.key(chord: .shift, pressed: true), .drop)
        XCTAssertEqual(capture.key(chord: .shift, pressed: false), .drop)
        XCTAssertFalse(capture.isCaptured)
    }

    func testTheSameComboTakesInputBack() {
        var capture = StreamKeyboardCapture()
        _ = pressCombo(&capture)
        liftCombo(&capture)
        XCTAssertEqual(pressCombo(&capture).last, .recapture)
        XCTAssertTrue(capture.isCaptured)
        XCTAssertEqual(capture.key(chord: nil, pressed: true), .forward)
    }

    func testHoldingTheComboDoesNotFlipItAgain() {
        var capture = StreamKeyboardCapture()
        XCTAssertEqual(pressCombo(&capture).last, .release)
        // pressing a combo key again without lifting the others is not a new combo
        XCTAssertEqual(capture.key(chord: .shift, pressed: true), .drop)
        XCTAssertFalse(capture.isCaptured)
        // lifting one and pressing it again is
        _ = capture.key(chord: .shift, pressed: false)
        XCTAssertEqual(capture.key(chord: .shift, pressed: true), .recapture)
    }

    func testTwoOfThreeKeysNeverRelease() {
        var capture = StreamKeyboardCapture()
        for pair in [[ReleaseChordKey.control, .option], [.control, .shift], [.option, .shift]] {
            for key in pair { XCTAssertEqual(capture.key(chord: key, pressed: true), .forward) }
            for key in pair { _ = capture.key(chord: key, pressed: false) }
        }
        XCTAssertTrue(capture.isCaptured)
    }

    func testResetGivesInputBackToTheHost() {
        var capture = StreamKeyboardCapture()
        _ = pressCombo(&capture)
        capture.reset()
        XCTAssertTrue(capture.isCaptured)
        XCTAssertEqual(capture.key(chord: .control, pressed: true), .forward)
    }
}
