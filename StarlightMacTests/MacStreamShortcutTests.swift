import AppKit
import StarlightCore
import XCTest
@testable import Starlight

@MainActor
final class MacStreamShortcutTests: XCTestCase {
    private static let chord: NSEvent.ModifierFlags = [.control, .option, .shift]

    private final class Sink: MacInputEventSink, @unchecked Sendable {
        var keys: [(vk: Int16, action: CChar)] = []
        var moves = 0
        var positions = 0
        var texts: [String] = []
        func sendKey(vk: Int16, action: CChar, modifiers: CChar, flags: CChar) { keys.append((vk, action)) }
        func sendMouseMove(dx: Int16, dy: Int16) { moves += 1 }
        func sendMousePosition(x: Int16, y: Int16, referenceWidth: Int16, referenceHeight: Int16) { positions += 1 }
        var buttonEvents = 0
        func sendMouseButton(action: CChar, button: Int32) { buttonEvents += 1 }
        func sendScroll(vertical: Int16, horizontal: Int16) {}
        func sendText(_ text: String) { texts.append(text) }
    }

    private final class Cursor: MacCursorCaptureDriver {
        var acquired = false
        var hidden = false
        func acquire(warpTo point: CGPoint?) { acquired = true }
        func release() { acquired = false }
        func setPointerHidden(_ hidden: Bool) { self.hidden = hidden }
    }

    private func makeController() -> (MacInputCaptureController, Sink, Cursor) {
        let sink = Sink()
        let cursor = Cursor()
        let controller = MacInputCaptureController(sink: sink, cursorDriver: cursor)
        controller.isStreamActive = true
        return (controller, sink, cursor)
    }

    func testEveryMoonlightLetterHasAShortcut() {
        XCTAssertEqual(Set(MacStreamShortcut.allCases.map(\.rawValue)), Set("qezxsmclkvd".map(String.init)))
        let positions: [(UInt16, MacStreamShortcut)] = [
            (0x0C, .disconnect), (0x0E, .disconnectAndQuit), (0x06, .toggleCapture), (0x07, .toggleFullScreen),
            (0x01, .toggleStats), (0x2E, .toggleMouseMode), (0x08, .toggleCursor), (0x25, .togglePointerLock),
            (0x28, .toggleSystemKeys), (0x09, .typeClipboard), (0x02, .minimize)
        ]
        XCTAssertEqual(positions.count, MacStreamShortcut.allCases.count)
        for (keyCode, shortcut) in positions {
            XCTAssertEqual(MacStreamShortcut.match(keyCode: keyCode, characters: nil, modifierFlags: Self.chord), shortcut)
            XCTAssertEqual(MacStreamShortcut.match(keyCode: 0xFF, characters: shortcut.rawValue.uppercased(), modifierFlags: Self.chord), shortcut)
        }
        XCTAssertNil(MacStreamShortcut.match(keyCode: 0x0C, characters: "q", modifierFlags: [.control, .option]))
        XCTAssertNil(MacStreamShortcut.match(keyCode: 0x0C, characters: "q", modifierFlags: [.command]))
        XCTAssertNil(MacStreamShortcut.match(keyCode: 0x05, characters: "g", modifierFlags: Self.chord))
    }

    func testPressedShortcutReachesTheStreamViewCapturedOrNot() throws {
        let (controller, sink, _) = makeController()
        let view = MacInputCaptureHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.controller = controller
        var received: [MacStreamShortcut] = []
        view.onShortcut = { received.append($0) }
        let window = KeyWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }

        func press() throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: Self.chord, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "Q",
                charactersIgnoringModifiers: "Q", isARepeat: false, keyCode: 0x0C
            ))
            NSApp.sendEvent(event)
        }
        try press()
        XCTAssertEqual(received, [.disconnect])
        controller.enterCapture()
        try press()
        XCTAssertEqual(received, [.disconnect, .disconnect])
        XCTAssertFalse(sink.keys.contains { $0.vk == 0x51 })
    }

    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }

    func testClickingThePictureGrabsWithoutClickingTheGame() throws {
        let (controller, sink, _) = makeController()
        let view = MacInputCaptureHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.controller = controller
        view.videoSize = CGSize(width: 400, height: 200)
        var grabs = 0
        view.onGrab = { grabs += 1; controller.enterCapture() }
        func click(_ type: NSEvent.EventType, y: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: NSPoint(x: 200, y: y), modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
        }
        view.mouseDown(with: try click(.leftMouseDown, y: 10))
        XCTAssertEqual(grabs, 0, "a click on the black bar does not grab")
        view.mouseDown(with: try click(.leftMouseDown, y: 150))
        XCTAssertEqual(grabs, 1)
        XCTAssertTrue(controller.isCaptured)
        XCTAssertTrue(controller.handleMouseButton(buttonNumber: 0, pressed: false))
        XCTAssertEqual(sink.buttonEvents, 0)
        XCTAssertTrue(controller.handleMouseButton(buttonNumber: 0, pressed: true))
        XCTAssertTrue(controller.handleMouseButton(buttonNumber: 0, pressed: false))
        XCTAssertEqual(sink.buttonEvents, 2)
        XCTAssertTrue(view.acceptsFirstMouse(for: nil))
    }

    func testShortcutDoesNotReleaseCaptureOrLeaveKeysHeld() {
        let (controller, sink, _) = makeController()
        controller.enterCapture()
        _ = controller.handleFlagsChanged(keyCode: 0x3B, modifierFlags: [.control])
        _ = controller.handleFlagsChanged(keyCode: 0x3A, modifierFlags: [.control, .option])
        _ = controller.handleFlagsChanged(keyCode: 0x38, modifierFlags: Self.chord)
        controller.prepareForShortcut()
        _ = controller.handleFlagsChanged(keyCode: 0x38, modifierFlags: [.control, .option])
        XCTAssertTrue(controller.isCaptured)
        let downs = sink.keys.filter { $0.action == CChar(KEY_ACTION_DOWN) }.map(\.vk)
        let ups = sink.keys.filter { $0.action == CChar(KEY_ACTION_UP) }.map(\.vk)
        XCTAssertTrue(Set(downs).isSubset(of: Set(ups)))
    }

    func testDesktopMouseKeepsTheKeyboardAndMapsThePointer() {
        let (controller, sink, cursor) = makeController()
        controller.enterCapture()
        XCTAssertTrue(cursor.acquired)
        controller.toggleMouseMode()
        XCTAssertTrue(controller.isCaptured)
        XCTAssertFalse(cursor.acquired)
        XCTAssertEqual(controller.pointerMode(), .absolute)
        XCTAssertFalse(controller.handleMouseMoved(deltaX: 5, deltaY: 5))
        let size = CGSize(width: 100, height: 100)
        XCTAssertTrue(controller.handleAbsoluteMouseMoved(point: CGPoint(x: 50, y: 50), in: size, videoSize: size))
        XCTAssertTrue(controller.handleKeyDown(keyCode: 0x0D, modifierFlags: []))
        XCTAssertEqual(sink.positions, 1)

        controller.togglePointerHidden()
        XCTAssertTrue(cursor.hidden)
        XCTAssertFalse(controller.confinesPointer)
        controller.togglePointerLock()
        XCTAssertTrue(controller.confinesPointer)
        controller.releaseCapture()
        XCTAssertFalse(cursor.hidden)
        XCTAssertFalse(controller.confinesPointer)

        controller.toggleMouseMode()
        XCTAssertEqual(controller.pointerMode(), .relative)
        XCTAssertTrue(cursor.acquired)
    }

    func testCommandShortcutsCanStayOnTheMac() {
        let (controller, sink, _) = makeController()
        controller.enterCapture()
        XCTAssertTrue(controller.handlePerformKeyEquivalent(modifierFlags: [.command]))
        controller.toggleCommandShortcuts()
        XCTAssertFalse(controller.handlePerformKeyEquivalent(modifierFlags: [.command]))
        XCTAssertFalse(controller.handleKeyDown(keyCode: 0x08, modifierFlags: [.command]))
        XCTAssertTrue(sink.keys.isEmpty)
        XCTAssertTrue(controller.handleKeyDown(keyCode: 0x08, modifierFlags: []))
    }

    func testClipboardTypesWithSingleNewlines() {
        let (controller, sink, _) = makeController()
        var notices: [String] = []
        controller.onNotice = { notices.append($0) }
        controller.typeText("one\r\ntwo")
        controller.typeText(nil)
        XCTAssertEqual(sink.texts, ["one\ntwo"])
        XCTAssertEqual(notices.count, 1)
    }

    func testRailHidesAfterAMomentAndReturnsInItsCorner() async throws {
        let rail = MacRailVisibility(revealTime: .milliseconds(60), leaveTime: .milliseconds(40))
        rail.setMode(.autoHide)
        XCTAssertTrue(rail.isShown)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(rail.isShown)

        rail.setHovering(true)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(rail.isShown)

        rail.menuDidOpen()
        rail.setHovering(false)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(rail.isShown, "an open menu keeps the controls up")
        rail.menuDidClose()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(rail.isShown)

        rail.setHovering(false)
        XCTAssertFalse(rail.isShown)
        rail.setMode(.always)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(rail.isShown)
        rail.setMode(.off)
        XCTAssertFalse(rail.isShown)
        rail.setHovering(true)
        XCTAssertFalse(rail.isShown)
    }
}
