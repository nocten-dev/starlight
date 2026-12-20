import XCTest
@testable import Starlight

final class StreamRailTests: XCTestCase {
    func testStreamRailHasFiveStableButtonsOnlyWhileStreaming() {
        XCTAssertTrue(StreamRailPolicy.buttons(for: .idle).isEmpty)
        XCTAssertTrue(StreamRailPolicy.buttons(for: .connecting(stage: "Starting")).isEmpty)
        XCTAssertTrue(StreamRailPolicy.buttons(for: .pausedForResume).isEmpty)
        XCTAssertTrue(StreamRailPolicy.buttons(for: .ended(nil)).isEmpty)

        let buttons = StreamRailPolicy.buttons(for: .streaming, isMac: false)
        XCTAssertEqual(buttons.count, 5)
        XCTAssertEqual(buttons, [.keyboard, .touchMode, .stats, .specialKeys, .disconnect])

        let macButtons = StreamRailPolicy.buttons(for: .streaming, isMac: true)
        XCTAssertEqual(macButtons, [.stats, .specialKeys, .disconnect])
    }

    func testStreamRailDimsWhenControllerDrivesAndReturnsOnTouch() {
        XCTAssertEqual(
            StreamRailPolicy.displayState(
                streamState: .connecting(stage: "Handshake"),
                controllerConnected: false,
                controllerDriving: false,
                revealedByTouch: false
            ),
            .hidden
        )

        XCTAssertEqual(
            StreamRailPolicy.displayState(
                streamState: .streaming,
                controllerConnected: false,
                controllerDriving: false,
                revealedByTouch: false
            ),
            .visible
        )

        XCTAssertEqual(
            StreamRailPolicy.displayState(
                streamState: .streaming,
                controllerConnected: true,
                controllerDriving: true,
                revealedByTouch: false
            ),
            .dimmed
        )

        XCTAssertEqual(
            StreamRailPolicy.displayState(
                streamState: .streaming,
                controllerConnected: true,
                controllerDriving: true,
                revealedByTouch: true
            ),
            .visible
        )

        XCTAssertEqual(
            StreamRailPolicy.displayState(
                streamState: .streaming,
                mode: .always,
                controllerConnected: true,
                controllerDriving: true,
                revealedByTouch: false
            ),
            .visible
        )

        XCTAssertEqual(
            StreamRailPolicy.displayState(
                streamState: .streaming,
                mode: .off,
                controllerConnected: false,
                controllerDriving: false,
                revealedByTouch: true
            ),
            .hidden
        )
    }

    func testSpecialKeyShortcutsEmitExpectedKeySequences() {
        var emitted: [(Int16, CChar, CChar)] = []
        SpecialKeyShortcut.escape.send { emitted.append(($0, $1, $2)) }
        XCTAssertEqual(emitted.count, 2)
        XCTAssertEqual(emitted[0].0, 0x1B)
        XCTAssertEqual(emitted[0].1, CChar(KEY_ACTION_DOWN))
        XCTAssertEqual(emitted[1].1, CChar(KEY_ACTION_UP))

        emitted.removeAll()
        SpecialKeyShortcut.altTab.send { emitted.append(($0, $1, $2)) }
        XCTAssertEqual(emitted.map(\.0), [0xA4, 0x09, 0x09, 0xA4])

        emitted.removeAll()
        SpecialKeyShortcut.ctrlAltDelete.send { emitted.append(($0, $1, $2)) }
        XCTAssertEqual(emitted.map(\.0), [0xA2, 0xA4, 0x2E, 0x2E, 0xA4, 0xA2])

        emitted.removeAll()
        SpecialKeyShortcut.functionKey(12).send { emitted.append(($0, $1, $2)) }
        XCTAssertEqual(emitted.map(\.0), [0x7B, 0x7B])
    }
}
