import AppKit
import StarlightCore
import XCTest
@testable import Starlight

private final class RecordingInputSink: MacInputEventSink, @unchecked Sendable {
    struct KeyEvent: Equatable {
        let vk: Int16
        let action: CChar
        let modifiers: CChar
        let flags: CChar

        init(vk: Int16, action: CChar, modifiers: CChar, flags: CChar = 0) {
            self.vk = vk
            self.action = action
            self.modifiers = modifiers
            self.flags = flags
        }
    }

    struct MouseButtonEvent: Equatable {
        let action: CChar
        let button: Int32
    }

    var keys: [KeyEvent] = []
    var moves: [(Int16, Int16)] = []
    var positions: [MacPointerPosition] = []
    var buttons: [MouseButtonEvent] = []
    var scrolls: [(Int16, Int16)] = []

    func sendKey(vk: Int16, action: CChar, modifiers: CChar, flags: CChar) {
        keys.append(KeyEvent(vk: vk, action: action, modifiers: modifiers, flags: flags))
    }

    func sendMouseMove(dx: Int16, dy: Int16) {
        moves.append((dx, dy))
    }

    func sendMousePosition(x: Int16, y: Int16, referenceWidth: Int16, referenceHeight: Int16) {
        positions.append(MacPointerPosition(x: x, y: y, referenceWidth: referenceWidth, referenceHeight: referenceHeight))
    }

    func sendMouseButton(action: CChar, button: Int32) {
        buttons.append(MouseButtonEvent(action: action, button: button))
    }

    func sendScroll(vertical: Int16, horizontal: Int16) {
        scrolls.append((vertical, horizontal))
    }

    var texts: [String] = []

    func sendText(_ text: String) {
        texts.append(text)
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

    var isPointerHidden = false

    func setPointerHidden(_ hidden: Bool) {
        isPointerHidden = hidden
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

    func testKeyCodeMapCoversJISKeysAndNonNormalizedFlags() {
        let nonNormalized = CChar(SS_KBE_FLAG_NON_NORMALIZED)
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x5D), MacMappedKey(vk: 0xDC, flags: nonNormalized)) // kVK_JIS_Yen
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x5E), MacMappedKey(vk: 0xE2, flags: nonNormalized)) // JIS Ro (0x5E)
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x5F), MacMappedKey(vk: 0x6C, flags: 0)) // kVK_JIS_KeypadComma
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x66), MacMappedKey(vk: 0x1D, flags: 0)) // kVK_JIS_Eisu
        XCTAssertEqual(MacKeyCodeMap.map(keyCode: 0x68), MacMappedKey(vk: 0x1C, flags: 0)) // kVK_JIS_Kana
    }

    @MainActor
    func testCaptureControllerForwardsAndFlushesNonNormalizedJISFlags() {
        let nonNormalized = CChar(SS_KBE_FLAG_NON_NORMALIZED)
        let sink = RecordingInputSink()
        let cursor = RecordingCursorDriver()
        let controller = MacInputCaptureController(sink: sink, cursorDriver: cursor)
        controller.isStreamActive = true
        controller.enterCapture()

        XCTAssertTrue(controller.handleKeyDown(keyCode: 0x5D, modifierFlags: []))
        XCTAssertTrue(controller.handleKeyUp(keyCode: 0x5D, modifierFlags: []))
        XCTAssertTrue(controller.handleKeyDown(keyCode: 0x5E, modifierFlags: []))
        XCTAssertTrue(controller.handleKeyDown(keyCode: 0x68, modifierFlags: []))
        controller.releaseCapture()

        XCTAssertEqual(sink.keys, [
            .init(vk: 0xDC, action: CChar(KEY_ACTION_DOWN), modifiers: 0, flags: nonNormalized),
            .init(vk: 0xDC, action: CChar(KEY_ACTION_UP), modifiers: 0, flags: nonNormalized),
            .init(vk: 0xE2, action: CChar(KEY_ACTION_DOWN), modifiers: 0, flags: nonNormalized),
            .init(vk: 0x1C, action: CChar(KEY_ACTION_DOWN), modifiers: 0, flags: 0),
            .init(vk: 0xE2, action: CChar(KEY_ACTION_UP), modifiers: 0, flags: nonNormalized),
            .init(vk: 0x1C, action: CChar(KEY_ACTION_UP), modifiers: 0, flags: 0)
        ])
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
        XCTAssertTrue(controller.isCaptured)
        XCTAssertTrue(controller.handleFlagsChanged(keyCode: 0x38, modifierFlags: [.control, .option]))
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

    @MainActor
    func testAbsoluteMouseMoveMapsOverWindowAndClampsOnBars() {
        let sink = RecordingInputSink()
        let cursor = RecordingCursorDriver()
        let controller = MacInputCaptureController(sink: sink, cursorDriver: cursor)
        let view = CGSize(width: 1920, height: 1200)
        let video = CGSize(width: 1920, height: 1080)

        XCTAssertFalse(controller.handleAbsoluteMouseMoved(point: CGPoint(x: 960, y: 600), in: view, videoSize: video))

        controller.isStreamActive = true
        XCTAssertEqual(controller.pointerMode(), .absolute)
        XCTAssertTrue(controller.handleAbsoluteMouseMoved(point: CGPoint(x: 960, y: 600), in: view, videoSize: video))
        XCTAssertTrue(controller.handleAbsoluteMouseMoved(point: CGPoint(x: 200, y: 1180), in: view, videoSize: video))
        XCTAssertFalse(controller.handleAbsoluteMouseMoved(point: CGPoint(x: 960, y: 600), in: view, videoSize: video, isWindowKey: false))

        XCTAssertEqual(sink.positions, [
            MacPointerPosition(x: 960, y: 540, referenceWidth: 1920, referenceHeight: 1080),
            MacPointerPosition(x: 200, y: 0, referenceWidth: 1920, referenceHeight: 1080)
        ])
    }

    @MainActor
    func testAbsoluteClicksAndScrollForwardOverPictureAndIgnoreBars() {
        let sink = RecordingInputSink()
        let cursor = RecordingCursorDriver()
        let controller = MacInputCaptureController(sink: sink, cursorDriver: cursor)
        controller.isStreamActive = true
        let view = CGSize(width: 1920, height: 1200)
        let video = CGSize(width: 1920, height: 1080)

        XCTAssertFalse(controller.handleAbsoluteMouseButton(buttonNumber: 0, pressed: true, at: CGPoint(x: 500, y: 20), in: view, videoSize: video))
        XCTAssertFalse(controller.handleAbsoluteScroll(deltaX: 0, deltaY: 1, precise: false, at: CGPoint(x: 500, y: 20), in: view, videoSize: video))
        XCTAssertTrue(sink.buttons.isEmpty)
        XCTAssertTrue(sink.scrolls.isEmpty)

        XCTAssertTrue(controller.handleAbsoluteMouseButton(buttonNumber: 0, pressed: true, at: CGPoint(x: 480, y: 870), in: view, videoSize: video))
        XCTAssertTrue(controller.handleAbsoluteMouseMoved(point: CGPoint(x: 480, y: 20), in: view, videoSize: video))
        XCTAssertTrue(controller.handleAbsoluteMouseButton(buttonNumber: 0, pressed: false, at: CGPoint(x: 480, y: 20), in: view, videoSize: video))
        XCTAssertFalse(controller.handleAbsoluteMouseButton(buttonNumber: 0, pressed: false, at: CGPoint(x: 480, y: 600), in: view, videoSize: video))

        XCTAssertTrue(controller.handleAbsoluteMouseButton(buttonNumber: 1, pressed: true, at: CGPoint(x: 960, y: 600), in: view, videoSize: video))
        XCTAssertTrue(controller.handleAbsoluteMouseButton(buttonNumber: 1, pressed: false, at: CGPoint(x: 960, y: 600), in: view, videoSize: video))
        XCTAssertTrue(controller.handleAbsoluteScroll(deltaX: 1.5, deltaY: 2.0, precise: true, at: CGPoint(x: 960, y: 600), in: view, videoSize: video))

        XCTAssertEqual(sink.buttons, [
            .init(action: CChar(BUTTON_ACTION_PRESS), button: BUTTON_LEFT),
            .init(action: CChar(BUTTON_ACTION_RELEASE), button: BUTTON_LEFT),
            .init(action: CChar(BUTTON_ACTION_PRESS), button: BUTTON_RIGHT),
            .init(action: CChar(BUTTON_ACTION_RELEASE), button: BUTTON_RIGHT)
        ])
        XCTAssertEqual(sink.positions.prefix(3), [
            MacPointerPosition(x: 480, y: 270, referenceWidth: 1920, referenceHeight: 1080),
            MacPointerPosition(x: 480, y: 1080, referenceWidth: 1920, referenceHeight: 1080),
            MacPointerPosition(x: 480, y: 1080, referenceWidth: 1920, referenceHeight: 1080)
        ])
        XCTAssertEqual(sink.scrolls.count, 1)
        XCTAssertEqual(sink.scrolls[0].0, 20)
        XCTAssertEqual(sink.scrolls[0].1, -15)
    }

    @MainActor
    func testReleaseChordMovesFromRelativeCaptureToAbsoluteMode() {
        let sink = RecordingInputSink()
        let cursor = RecordingCursorDriver()
        let controller = MacInputCaptureController(sink: sink, cursorDriver: cursor)
        controller.isStreamActive = true
        let view = CGSize(width: 1920, height: 1080)
        let video = CGSize(width: 1920, height: 1080)

        controller.enterCapture()
        XCTAssertEqual(controller.pointerMode(), .relative)
        XCTAssertFalse(controller.handleAbsoluteMouseMoved(point: CGPoint(x: 500, y: 500), in: view, videoSize: video))
        XCTAssertTrue(controller.handleMouseMoved(deltaX: 10, deltaY: -5))

        XCTAssertTrue(controller.handleFlagsChanged(keyCode: 0x38, modifierFlags: [.control, .option, .shift]))
        XCTAssertTrue(controller.isCaptured)
        XCTAssertTrue(controller.handleFlagsChanged(keyCode: 0x38, modifierFlags: [.control, .option]))
        XCTAssertFalse(controller.isCaptured)
        XCTAssertEqual(controller.pointerMode(), .absolute)

        XCTAssertFalse(controller.handleMouseMoved(deltaX: 10, deltaY: -5))
        XCTAssertTrue(controller.handleAbsoluteMouseMoved(point: CGPoint(x: 500, y: 540), in: view, videoSize: video))
        XCTAssertEqual(sink.moves.count, 1)
        XCTAssertEqual(sink.positions, [MacPointerPosition(x: 500, y: 540, referenceWidth: 1920, referenceHeight: 1080)])
    }

    @MainActor
    func testResignKeyAndEnterCaptureFlushHeldAbsoluteButtons() {
        let sink = RecordingInputSink()
        let cursor = RecordingCursorDriver()
        let controller = MacInputCaptureController(sink: sink, cursorDriver: cursor)
        controller.isStreamActive = true
        let view = CGSize(width: 1920, height: 1080)
        let video = CGSize(width: 1920, height: 1080)

        XCTAssertTrue(controller.handleAbsoluteMouseButton(buttonNumber: 0, pressed: true, at: CGPoint(x: 500, y: 500), in: view, videoSize: video))
        controller.handleWindowResignedKey()
        XCTAssertEqual(sink.buttons.last, .init(action: CChar(BUTTON_ACTION_RELEASE), button: BUTTON_LEFT))

        XCTAssertTrue(controller.handleAbsoluteMouseButton(buttonNumber: 2, pressed: true, at: CGPoint(x: 500, y: 500), in: view, videoSize: video))
        controller.enterCapture()
        XCTAssertEqual(sink.buttons.last, .init(action: CChar(BUTTON_ACTION_RELEASE), button: BUTTON_MIDDLE))
    }

    @MainActor
    func testAbsolutePointerInFillAndStretchFollowsScalingMode() {
        let sink = RecordingInputSink()
        let cursor = RecordingCursorDriver()
        let controller = MacInputCaptureController(sink: sink, cursorDriver: cursor)
        controller.isStreamActive = true
        let view = CGSize(width: 1920, height: 1200)
        let video = CGSize(width: 1920, height: 1080)

        // Top strip y=1180 is a letterbox bar in fit, but active picture in fill and stretch.
        XCTAssertFalse(controller.handleAbsoluteMouseButton(buttonNumber: 0, pressed: true, at: CGPoint(x: 0, y: 1180), in: view, videoSize: video, scalingMode: .fit))

        XCTAssertTrue(controller.handleAbsoluteMouseButton(buttonNumber: 0, pressed: true, at: CGPoint(x: 0, y: 1200), in: view, videoSize: video, scalingMode: .fill))
        XCTAssertTrue(controller.handleAbsoluteMouseButton(buttonNumber: 0, pressed: false, at: CGPoint(x: 1920, y: 0), in: view, videoSize: video, scalingMode: .fill))
        XCTAssertTrue(controller.handleAbsoluteScroll(deltaX: 0, deltaY: 1, precise: false, at: CGPoint(x: 960, y: 20), in: view, videoSize: video, scalingMode: .fill))

        XCTAssertTrue(controller.handleAbsoluteMouseButton(buttonNumber: 1, pressed: true, at: CGPoint(x: 480, y: 900), in: view, videoSize: video, scalingMode: .stretch))
        XCTAssertTrue(controller.handleAbsoluteMouseButton(buttonNumber: 1, pressed: false, at: CGPoint(x: 480, y: 900), in: view, videoSize: video, scalingMode: .stretch))

        XCTAssertEqual(sink.positions, [
            MacPointerPosition(x: 96, y: 0, referenceWidth: 1920, referenceHeight: 1080),
            MacPointerPosition(x: 1824, y: 1080, referenceWidth: 1920, referenceHeight: 1080),
            MacPointerPosition(x: 480, y: 270, referenceWidth: 1920, referenceHeight: 1080),
            MacPointerPosition(x: 480, y: 270, referenceWidth: 1920, referenceHeight: 1080)
        ])
        XCTAssertEqual(sink.scrolls.count, 1)
    }
}
