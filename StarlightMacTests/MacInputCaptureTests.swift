import AppKit
import StarlightCore
import XCTest
@testable import Starlight

private final class RecordingInputSink: MacInputEventSink, @unchecked Sendable {
    struct KeyEvent: Equatable {
        let vk: Int16
        let action: CChar
        let modifiers: CChar
    }

    struct MouseButtonEvent: Equatable {
        let action: CChar
        let button: Int32
    }

    var keys: [KeyEvent] = []
    var moves: [(Int16, Int16)] = []
    var buttons: [MouseButtonEvent] = []
    var scrolls: [(Int16, Int16)] = []

    func sendKey(vk: Int16, action: CChar, modifiers: CChar) {
        keys.append(KeyEvent(vk: vk, action: action, modifiers: modifiers))
    }

    func sendMouseMove(dx: Int16, dy: Int16) {
        moves.append((dx, dy))
    }

    func sendMouseButton(action: CChar, button: Int32) {
        buttons.append(MouseButtonEvent(action: action, button: button))
    }

    func sendScroll(vertical: Int16, horizontal: Int16) {
        scrolls.append((vertical, horizontal))
    }
}

@MainActor
private final class RecordingCursorDriver: MacCursorCaptureDriver {
    var acquireCount = 0
    var releaseCount = 0
    var lastWarpPoint: CGPoint?

    func acquire(warpTo point: CGPoint?) {
        acquireCount += 1
        lastWarpPoint = point
    }

    func release() {
        releaseCount += 1
    }
}

final class MacInputCaptureTests: XCTestCase {
    func testKeyCodeMapCoversLettersDigitsFunctionAndExtendedKeys() {
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x00), MacMappedKey(vk: 0x41)) // A
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x0D), MacMappedKey(vk: 0x57)) // W
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x01), MacMappedKey(vk: 0x53)) // S
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x02), MacMappedKey(vk: 0x44)) // D
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x1D), MacMappedKey(vk: 0x30)) // 0
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x12), MacMappedKey(vk: 0x31)) // 1
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x31), MacMappedKey(vk: 0x20)) // Space
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x35), MacMappedKey(vk: 0x1B)) // Escape
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x7A), MacMappedKey(vk: 0x70)) // F1
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x6F), MacMappedKey(vk: 0x7B)) // F12
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x0A), MacMappedKey(vk: 0xE2)) // ISO Section

        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x7B), MacMappedKey(vk: 0x25, isExtended: true)) // LeftArrow
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x7E), MacMappedKey(vk: 0x26, isExtended: true)) // UpArrow
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x75), MacMappedKey(vk: 0x2E, isExtended: true)) // ForwardDelete
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x4C), MacMappedKey(vk: 0x0D, isExtended: true)) // KeypadEnter
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x4B), MacMappedKey(vk: 0x6F, isExtended: true)) // KeypadDivide

        XCTAssertNil(MacKeyCodeMap.map(keyCode: 0xFF))
    }

    func testCommandMapsToHostWindowsKeyAndReleaseChordRequiresCtrlOptionShift() {
        XCTAssertEqual(
            MacKeyCodeMap.map(keyCode: 0x37),
            MacMappedKey(vk: 0x5B, isExtended: true, modifierBit: CChar(MODIFIER_META))
        )
        XCTAssertEqual(
            MacKeyCodeMap.map(keyCode: 0x36),
            MacMappedKey(vk: 0x5C, isExtended: true, modifierBit: CChar(MODIFIER_META))
        )

        XCTAssertTrue(MacKeyCodeMap.isReleaseChord([.control, .option, .shift]))
        XCTAssertTrue(MacKeyCodeMap.isReleaseChord([.control, .option, .shift, .command]))
        XCTAssertFalse(MacKeyCodeMap.isReleaseChord([.control, .option]))
        XCTAssertFalse(MacKeyCodeMap.isReleaseChord([.command, .shift]))
    }

    func testMouseButtonMappingCoversStandardAndSideButtons() {
        XCTAssertEqual(MacKeyCodeMap.mouseButton(forAppKitButtonNumber: 0), BUTTON_LEFT)
        XCTAssertEqual(MacKeyCodeMap.mouseButton(forAppKitButtonNumber: 1), BUTTON_RIGHT)
        XCTAssertEqual(MacKeyCodeMap.mouseButton(forAppKitButtonNumber: 2), BUTTON_MIDDLE)
        XCTAssertEqual(MacKeyCodeMap.mouseButton(forAppKitButtonNumber: 3), BUTTON_X1)
        XCTAssertEqual(MacKeyCodeMap.mouseButton(forAppKitButtonNumber: 4), BUTTON_X2)
        XCTAssertNil(MacKeyCodeMap.mouseButton(forAppKitButtonNumber: 9))
    }

    @MainActor
    func testCaptureLifecycleRequiresActiveStreamAndBalancesCursorCalls() {
        let sink = RecordingInputSink()
        let cursor = RecordingCursorDriver()
        let controller = MacInputCaptureController(sink: sink, cursorDriver: cursor)

        controller.enterCapture(warpTo: CGPoint(x: 500, y: 400))
        XCTAssertFalse(controller.isCaptured)
        XCTAssertEqual(cursor.acquireCount, 0)

        controller.isStreamActive = true
        controller.enterCapture(warpTo: CGPoint(x: 500, y: 400))
        controller.enterCapture(warpTo: CGPoint(x: 600, y: 400))
        XCTAssertTrue(controller.isCaptured)
        XCTAssertEqual(cursor.acquireCount, 1)
        XCTAssertEqual(cursor.lastWarpPoint, CGPoint(x: 500, y: 400))

        controller.releaseCapture()
        controller.releaseCapture()
        XCTAssertFalse(controller.isCaptured)
        XCTAssertEqual(cursor.releaseCount, 1)

        controller.enterCapture()
        XCTAssertTrue(controller.isCaptured)
        controller.isStreamActive = false
        XCTAssertFalse(controller.isCaptured)
        XCTAssertEqual(cursor.releaseCount, 2)
    }

    @MainActor
    func testReleaseChordReleasesCaptureAndFlushesHeldKeysAndButtons() {
        let sink = RecordingInputSink()
        let cursor = RecordingCursorDriver()
        let controller = MacInputCaptureController(sink: sink, cursorDriver: cursor)
        controller.isStreamActive = true
        controller.enterCapture()

        XCTAssertTrue(controller.handleKeyDown(keyCode: 0x0D, modifierFlags: [])) // W
        XCTAssertTrue(controller.handleFlagsChanged(keyCode: 0x37, modifierFlags: [.command])) // Left Command -> Win
        XCTAssertTrue(controller.handleMouseButton(buttonNumber: 0, pressed: true))
        XCTAssertEqual(sink.keys.count, 2)
        XCTAssertEqual(sink.keys[1], .init(vk: 0x5B, action: CChar(KEY_ACTION_DOWN), modifiers: CChar(MODIFIER_META | MODIFIER_EXTENDED)))

        XCTAssertTrue(controller.handleFlagsChanged(keyCode: 0x38, modifierFlags: [.control, .option, .shift]))
        XCTAssertFalse(controller.isCaptured)
        XCTAssertEqual(cursor.releaseCount, 1)

        let keyUps = sink.keys.filter { $0.action == CChar(KEY_ACTION_UP) }
        XCTAssertEqual(keyUps.map(\.vk), [0x57, 0x5B])
        XCTAssertEqual(sink.buttons.last, .init(action: CChar(BUTTON_ACTION_RELEASE), button: BUTTON_LEFT))
    }

    @MainActor
    func testResignKeyAndResignActiveReleaseAndFlush() {
        let sink = RecordingInputSink()
        let cursor = RecordingCursorDriver()
        let controller = MacInputCaptureController(sink: sink, cursorDriver: cursor)
        controller.isStreamActive = true

        controller.enterCapture()
        _ = controller.handleKeyDown(keyCode: 0x00, modifierFlags: [])
        controller.handleWindowResignedKey()
        XCTAssertFalse(controller.isCaptured)
        XCTAssertEqual(sink.keys.last, .init(vk: 0x41, action: CChar(KEY_ACTION_UP), modifiers: 0))

        controller.enterCapture()
        _ = controller.handleMouseButton(buttonNumber: 1, pressed: true)
        controller.handleAppResignedActive()
        XCTAssertFalse(controller.isCaptured)
        XCTAssertEqual(sink.buttons.last, .init(action: CChar(BUTTON_ACTION_RELEASE), button: BUTTON_RIGHT))
    }

    @MainActor
    func testUncapturedEventsPassThroughAndCapturedConsumesMenuEquivalents() {
        let sink = RecordingInputSink()
        let cursor = RecordingCursorDriver()
        let controller = MacInputCaptureController(sink: sink, cursorDriver: cursor)
        controller.isStreamActive = true

        XCTAssertFalse(controller.handleKeyDown(keyCode: 0x0D, modifierFlags: []))
        XCTAssertFalse(controller.handleMouseMoved(deltaX: 12, deltaY: -4))
        XCTAssertFalse(controller.handleMouseButton(buttonNumber: 0, pressed: true))
        XCTAssertFalse(controller.handleScroll(deltaX: 0, deltaY: 2, precise: false))
        XCTAssertFalse(controller.handlePerformKeyEquivalent(modifierFlags: [.command]))
        XCTAssertTrue(sink.keys.isEmpty)
        XCTAssertTrue(sink.moves.isEmpty)

        controller.enterCapture()
        XCTAssertTrue(controller.handlePerformKeyEquivalent(modifierFlags: [.command]))
        XCTAssertTrue(controller.handleMouseMoved(deltaX: 12.4, deltaY: -4.6))
        XCTAssertTrue(controller.handleMouseMoved(deltaX: 0, deltaY: 0))
        XCTAssertEqual(sink.moves.count, 1)
        XCTAssertEqual(sink.moves[0].0, 12)
        XCTAssertEqual(sink.moves[0].1, -5)

        XCTAssertTrue(controller.handleScroll(deltaX: 1.5, deltaY: 2.0, precise: true))
        XCTAssertTrue(controller.handleScroll(deltaX: 0, deltaY: -1.0, precise: false))
        XCTAssertEqual(sink.scrolls.count, 2)
        XCTAssertEqual(sink.scrolls[0].0, 20)
        XCTAssertEqual(sink.scrolls[0].1, -15)
        XCTAssertEqual(sink.scrolls[1].0, -120)
        XCTAssertEqual(sink.scrolls[1].1, 0)
    }
}
