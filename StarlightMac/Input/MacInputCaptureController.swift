import AppKit
import CoreGraphics
import Observation
import StarlightCore

protocol MacInputEventSink: Sendable {
    func sendKey(vk: Int16, action: CChar, modifiers: CChar)
    func sendMouseMove(dx: Int16, dy: Int16)
    func sendMouseButton(action: CChar, button: Int32)
    func sendScroll(vertical: Int16, horizontal: Int16)
}

struct LimelightMacInputSink: MacInputEventSink {
    func sendKey(vk: Int16, action: CChar, modifiers: CChar) {
        LiSendKeyboardEvent(vk, action, modifiers)
    }

    func sendMouseMove(dx: Int16, dy: Int16) {
        LiSendMouseMoveEvent(dx, dy)
    }

    func sendMouseButton(action: CChar, button: Int32) {
        LiSendMouseButtonEvent(action, button)
    }

    func sendScroll(vertical: Int16, horizontal: Int16) {
        if vertical != 0 {
            LiSendHighResScrollEvent(vertical)
        }
        if horizontal != 0 {
            LiSendHighResHScrollEvent(horizontal)
        }
    }
}

@MainActor
protocol MacCursorCaptureDriver: AnyObject {
    func acquire(warpTo point: CGPoint?)
    func release()
}

@MainActor
final class CoreGraphicsCursorCaptureDriver: MacCursorCaptureDriver {
    nonisolated(unsafe) private var isAcquired = false

    func acquire(warpTo point: CGPoint?) {
        guard !isAcquired else { return }
        if let point {
            CGWarpMouseCursorPosition(point)
        }
        CGAssociateMouseAndMouseCursorPosition(0)
        NSCursor.hide()
        isAcquired = true
    }

    func release() {
        guard isAcquired else { return }
        isAcquired = false
        CGAssociateMouseAndMouseCursorPosition(1)
        NSCursor.unhide()
    }

    deinit {
        if isAcquired {
            CGAssociateMouseAndMouseCursorPosition(1)
            DispatchQueue.main.async {
                NSCursor.unhide()
            }
        }
    }
}

@MainActor
@Observable
final class MacInputCaptureController {
    private(set) var isCaptured = false
    var isStreamActive = false {
        didSet {
            if !isStreamActive {
                releaseCapture()
            }
        }
    }

    @ObservationIgnored private let sink: any MacInputEventSink
    @ObservationIgnored private let cursorDriver: any MacCursorCaptureDriver
    @ObservationIgnored private var heldKeys: [UInt16: MacMappedKey] = [:]
    @ObservationIgnored private var heldMouseButtons: Set<Int32> = []
    @ObservationIgnored private var activeModifiers: CChar = 0

    init(
        sink: any MacInputEventSink = LimelightMacInputSink(),
        cursorDriver: any MacCursorCaptureDriver = CoreGraphicsCursorCaptureDriver()
    ) {
        self.sink = sink
        self.cursorDriver = cursorDriver
    }

    func enterCapture(warpTo point: CGPoint? = nil) {
        guard isStreamActive, !isCaptured else { return }
        isCaptured = true
        cursorDriver.acquire(warpTo: point)
    }

    func releaseCapture() {
        guard isCaptured else { return }
        isCaptured = false
        flushHeldInputs()
        cursorDriver.release()
    }

    func toggleCapture(warpTo point: CGPoint? = nil) {
        if isCaptured {
            releaseCapture()
        } else {
            enterCapture(warpTo: point)
        }
    }

    func handleWindowResignedKey() {
        releaseCapture()
    }

    func handleAppResignedActive() {
        releaseCapture()
    }

    func handlePerformKeyEquivalent(modifierFlags: NSEvent.ModifierFlags) -> Bool {
        guard isCaptured else { return false }
        if MacKeyCodeMap.isReleaseChord(modifierFlags) {
            releaseCapture()
        }
        return true
    }

    func handleKeyDown(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags, isRepeat: Bool = false) -> Bool {
        guard isCaptured else { return false }
        if MacKeyCodeMap.isReleaseChord(modifierFlags) {
            releaseCapture()
            return true
        }
        activeModifiers = MacKeyCodeMap.modifierBit(for: modifierFlags)
        guard let mapped = MacKeyCodeMap.map(keyCode: keyCode) else {
            return true
        }
        heldKeys[keyCode] = mapped
        let mods = activeModifiers | (mapped.isExtended ? CChar(MODIFIER_EXTENDED) : 0)
        sink.sendKey(vk: mapped.vk, action: CChar(KEY_ACTION_DOWN), modifiers: mods)
        return true
    }

    func handleKeyUp(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) -> Bool {
        guard isCaptured else { return false }
        activeModifiers = MacKeyCodeMap.modifierBit(for: modifierFlags)
        guard let mapped = MacKeyCodeMap.map(keyCode: keyCode) else {
            return true
        }
        heldKeys.removeValue(forKey: keyCode)
        let mods = activeModifiers | (mapped.isExtended ? CChar(MODIFIER_EXTENDED) : 0)
        sink.sendKey(vk: mapped.vk, action: CChar(KEY_ACTION_UP), modifiers: mods)
        return true
    }

    func handleFlagsChanged(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) -> Bool {
        guard isCaptured else { return false }
        if MacKeyCodeMap.isReleaseChord(modifierFlags) {
            releaseCapture()
            return true
        }
        activeModifiers = MacKeyCodeMap.modifierBit(for: modifierFlags)
        guard let mapped = MacKeyCodeMap.map(keyCode: keyCode),
              let flag = MacKeyCodeMap.modifierFlag(forKeyCode: keyCode) else {
            return true
        }

        let isDown: Bool
        if flag == .capsLock {
            isDown = modifierFlags.contains(.capsLock)
        } else if !modifierFlags.contains(flag) {
            isDown = false
        } else {
            isDown = heldKeys[keyCode] == nil
        }

        if isDown {
            heldKeys[keyCode] = mapped
        } else {
            heldKeys.removeValue(forKey: keyCode)
        }

        let action = CChar(isDown ? KEY_ACTION_DOWN : KEY_ACTION_UP)
        let mods = activeModifiers | (mapped.isExtended ? CChar(MODIFIER_EXTENDED) : 0)
        sink.sendKey(vk: mapped.vk, action: action, modifiers: mods)
        return true
    }

    func handleMouseMoved(deltaX: CGFloat, deltaY: CGFloat) -> Bool {
        guard isCaptured else { return false }
        let dx = Int16(clamping: Int(deltaX.rounded()))
        let dy = Int16(clamping: Int(deltaY.rounded()))
        if dx != 0 || dy != 0 {
            sink.sendMouseMove(dx: dx, dy: dy)
        }
        return true
    }

    func handleMouseButton(buttonNumber: Int, pressed: Bool) -> Bool {
        guard isCaptured else { return false }
        guard let button = MacKeyCodeMap.mouseButton(forAppKitButtonNumber: buttonNumber) else {
            return true
        }
        if pressed {
            heldMouseButtons.insert(button)
        } else {
            heldMouseButtons.remove(button)
        }
        let action = CChar(pressed ? BUTTON_ACTION_PRESS : BUTTON_ACTION_RELEASE)
        sink.sendMouseButton(action: action, button: button)
        return true
    }

    func handleScroll(deltaX: CGFloat, deltaY: CGFloat, precise: Bool) -> Bool {
        guard isCaptured else { return false }
        let scale: CGFloat = precise ? 10.0 : 120.0
        let v = Int16(clamping: Int((deltaY * scale).rounded()))
        let h = Int16(clamping: Int((-deltaX * scale).rounded()))
        if v != 0 || h != 0 {
            sink.sendScroll(vertical: v, horizontal: h)
        }
        return true
    }

    private func flushHeldInputs() {
        let keysToRelease = heldKeys.sorted { $0.key < $1.key }
        heldKeys.removeAll()
        activeModifiers = 0
        for (_, mapped) in keysToRelease {
            let mods: CChar = mapped.isExtended ? CChar(MODIFIER_EXTENDED) : 0
            sink.sendKey(vk: mapped.vk, action: CChar(KEY_ACTION_UP), modifiers: mods)
        }

        let buttonsToRelease = heldMouseButtons.sorted()
        heldMouseButtons.removeAll()
        for button in buttonsToRelease {
            sink.sendMouseButton(action: CChar(BUTTON_ACTION_RELEASE), button: button)
        }
    }
}
