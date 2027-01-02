import AppKit
import CoreGraphics
import Observation
import StarlightCore

protocol MacInputEventSink: Sendable {
    func sendKey(vk: Int16, action: CChar, modifiers: CChar, flags: CChar)
    func sendMouseMove(dx: Int16, dy: Int16)
    func sendMousePosition(x: Int16, y: Int16, referenceWidth: Int16, referenceHeight: Int16)
    func sendMouseButton(action: CChar, button: Int32)
    func sendScroll(vertical: Int16, horizontal: Int16)
    func sendText(_ text: String)
}

struct LimelightMacInputSink: MacInputEventSink {
    func sendKey(vk: Int16, action: CChar, modifiers: CChar, flags: CChar) {
        LiSendKeyboardEvent2(vk, action, modifiers, flags)
    }

    func sendMouseMove(dx: Int16, dy: Int16) {
        LiSendMouseMoveEvent(dx, dy)
    }

    func sendMousePosition(x: Int16, y: Int16, referenceWidth: Int16, referenceHeight: Int16) {
        LiSendMousePositionEvent(x, y, referenceWidth, referenceHeight)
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

    func sendText(_ text: String) {
        var text = text
        text.withUTF8 { bytes in
            bytes.withMemoryRebound(to: CChar.self) { chars in
                guard let base = chars.baseAddress else { return }
                _ = LiSendUtf8TextEvent(base, UInt32(chars.count))
            }
        }
    }
}

@MainActor
protocol MacCursorCaptureDriver: AnyObject {
    func acquire(warpTo point: CGPoint?)
    func release()
    func setPointerHidden(_ hidden: Bool)
}

@MainActor
final class CoreGraphicsCursorCaptureDriver: MacCursorCaptureDriver {
    nonisolated(unsafe) private var isAcquired = false
    nonisolated(unsafe) private var isPointerHidden = false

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

    // NSCursor counts hides, so each one needs exactly one unhide.
    func setPointerHidden(_ hidden: Bool) {
        guard hidden != isPointerHidden else { return }
        isPointerHidden = hidden
        if hidden { NSCursor.hide() } else { NSCursor.unhide() }
    }

    deinit {
        if isPointerHidden {
            DispatchQueue.main.async { NSCursor.unhide() }
        }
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
    /// Desktop mouse: the pointer maps straight onto the picture while the keyboard stays captured.
    private(set) var usesDesktopMouse = false
    private(set) var hidesPointer = false
    private(set) var locksPointerToWindow = false
    private(set) var sendsCommandShortcuts = true
    var isStreamActive = false {
        didSet {
            if !isStreamActive {
                if isCaptured {
                    releaseCapture()
                } else {
                    flushHeldInputs()
                }
            }
        }
    }

    func pointerMode(isWindowKey: Bool = true) -> MacPointerMode {
        MacPointerPolicy.mode(
            isStreamActive: isStreamActive,
            isCaptured: isCaptured && !usesDesktopMouse,
            isWindowKey: isWindowKey
        )
    }

    @ObservationIgnored private let sink: any MacInputEventSink
    @ObservationIgnored private let cursorDriver: any MacCursorCaptureDriver
    @ObservationIgnored private var heldKeys: [UInt16: MacMappedKey] = [:]
    @ObservationIgnored private var heldMouseButtons: Set<Int32> = []
    @ObservationIgnored private var activeModifiers: CChar = 0
    @ObservationIgnored private var releaseChordHeld = false
    @ObservationIgnored var onNotice: ((String) -> Void)?

    init(
        sink: any MacInputEventSink = LimelightMacInputSink(),
        cursorDriver: any MacCursorCaptureDriver = CoreGraphicsCursorCaptureDriver()
    ) {
        self.sink = sink
        self.cursorDriver = cursorDriver
    }

    func enterCapture(warpTo point: CGPoint? = nil) {
        guard isStreamActive, !isCaptured else { return }
        flushHeldInputs()
        isCaptured = true
        applyPointer(warpTo: point)
    }

    private func applyPointer(warpTo point: CGPoint? = nil) {
        if isCaptured, !usesDesktopMouse {
            cursorDriver.setPointerHidden(false)
            cursorDriver.acquire(warpTo: point)
        } else {
            cursorDriver.release()
            cursorDriver.setPointerHidden(isCaptured && hidesPointer)
        }
    }

    var confinesPointer: Bool { isCaptured && usesDesktopMouse && locksPointerToWindow }

    func toggleMouseMode() {
        guard isStreamActive else { return }
        flushHeldInputs()
        usesDesktopMouse.toggle()
        isCaptured = true
        applyPointer()
        onNotice?(usesDesktopMouse ? "Desktop mouse" : "Game mouse")
    }

    func togglePointerHidden() {
        hidesPointer.toggle()
        if isCaptured { applyPointer() }
        onNotice?(hidesPointer ? "Mac pointer hidden in desktop mouse" : "Mac pointer shown in desktop mouse")
    }

    func togglePointerLock() {
        locksPointerToWindow.toggle()
        onNotice?(locksPointerToWindow ? "Pointer stays in the window in desktop mouse" : "Pointer can leave the window in desktop mouse")
    }

    func toggleCommandShortcuts() {
        flushHeldInputs()
        sendsCommandShortcuts.toggle()
        onNotice?(sendsCommandShortcuts ? "Command shortcuts go to the PC" : "Command shortcuts stay on the Mac")
    }

    func typeText(_ text: String?) {
        guard isStreamActive else { return }
        flushHeldInputs()
        guard let text, !text.isEmpty else {
            onNotice?("No text on the clipboard")
            return
        }
        sink.sendText(text.replacingOccurrences(of: "\r\n", with: "\n"))
    }

    /// Lifts everything the PC thinks is held, so a shortcut's own keys do not stay down there.
    func prepareForShortcut() {
        flushHeldInputs()
    }

    func releaseCapture() {
        guard isCaptured else { return }
        isCaptured = false
        flushHeldInputs()
        applyPointer()
    }

    func toggleCapture(warpTo point: CGPoint? = nil) {
        if isCaptured {
            releaseCapture()
        } else {
            enterCapture(warpTo: point)
        }
    }

    func handleWindowResignedKey() {
        if isCaptured {
            releaseCapture()
        } else {
            flushHeldInputs()
        }
    }

    func handleAppResignedActive() {
        if isCaptured {
            releaseCapture()
        } else {
            flushHeldInputs()
        }
    }

    func handlePerformKeyEquivalent(modifierFlags: NSEvent.ModifierFlags) -> Bool {
        guard isCaptured else { return false }
        return sendsCommandShortcuts || !modifierFlags.contains(.command)
    }

    func handleKeyDown(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags, isRepeat: Bool = false) -> Bool {
        guard isCaptured else { return false }
        releaseChordHeld = false
        if !sendsCommandShortcuts, modifierFlags.contains(.command) { return false }
        activeModifiers = MacKeyCodeMap.modifierBit(for: modifierFlags)
        guard let mapped = MacKeyCodeMap.map(keyCode: keyCode) else {
            return true
        }
        heldKeys[keyCode] = mapped
        let mods = activeModifiers | (mapped.isExtended ? CChar(MODIFIER_EXTENDED) : 0)
        sink.sendKey(vk: mapped.vk, action: CChar(KEY_ACTION_DOWN), modifiers: mods, flags: mapped.flags)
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
        sink.sendKey(vk: mapped.vk, action: CChar(KEY_ACTION_UP), modifiers: mods, flags: mapped.flags)
        return true
    }

    func handleFlagsChanged(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) -> Bool {
        guard isCaptured else { return false }
        // The bare chord releases on let-go, so a letter can still turn it into a shortcut.
        if MacKeyCodeMap.isReleaseChord(modifierFlags) {
            releaseChordHeld = true
            return true
        }
        if releaseChordHeld {
            releaseCapture()
            return true
        }
        if !sendsCommandShortcuts, MacKeyCodeMap.modifierFlag(forKeyCode: keyCode) == .command { return false }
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
        sink.sendKey(vk: mapped.vk, action: action, modifiers: mods, flags: mapped.flags)
        return true
    }

    func handleMouseMoved(deltaX: CGFloat, deltaY: CGFloat) -> Bool {
        guard isCaptured, !usesDesktopMouse else { return false }
        let dx = Int16(clamping: Int(deltaX.rounded()))
        let dy = Int16(clamping: Int(deltaY.rounded()))
        if dx != 0 || dy != 0 {
            sink.sendMouseMove(dx: dx, dy: dy)
        }
        return true
    }

    func handleMouseButton(buttonNumber: Int, pressed: Bool) -> Bool {
        guard isCaptured, !usesDesktopMouse else { return false }
        guard let button = MacKeyCodeMap.mouseButton(forAppKitButtonNumber: buttonNumber) else {
            return true
        }
        if pressed {
            heldMouseButtons.insert(button)
        } else if heldMouseButtons.remove(button) == nil {
            // The click that grabbed the mouse was never sent, so its release is not either.
            return true
        }
        let action = CChar(pressed ? BUTTON_ACTION_PRESS : BUTTON_ACTION_RELEASE)
        sink.sendMouseButton(action: action, button: button)
        return true
    }

    func handleScroll(deltaX: CGFloat, deltaY: CGFloat, precise: Bool) -> Bool {
        guard isCaptured, !usesDesktopMouse else { return false }
        sendScroll(deltaX: deltaX, deltaY: deltaY, precise: precise)
        return true
    }

    func handleAbsoluteMouseMoved(
        point: CGPoint,
        in viewSize: CGSize,
        videoSize: CGSize,
        scalingMode: VideoScalingMode = .fit,
        isWindowKey: Bool = true,
        isFlipped: Bool = false
    ) -> Bool {
        guard let mapped = MacPointerPolicy.position(
            of: point,
            in: viewSize,
            videoSize: videoSize,
            mode: pointerMode(isWindowKey: isWindowKey),
            scalingMode: scalingMode,
            isFlipped: isFlipped
        ) else {
            return false
        }
        sink.sendMousePosition(
            x: mapped.x,
            y: mapped.y,
            referenceWidth: mapped.referenceWidth,
            referenceHeight: mapped.referenceHeight
        )
        return true
    }

    func handleAbsoluteMouseButton(
        buttonNumber: Int,
        pressed: Bool,
        at point: CGPoint,
        in viewSize: CGSize,
        videoSize: CGSize,
        scalingMode: VideoScalingMode = .fit,
        isWindowKey: Bool = true,
        isFlipped: Bool = false
    ) -> Bool {
        let mode = pointerMode(isWindowKey: isWindowKey)
        guard mode == .absolute,
              let button = MacKeyCodeMap.mouseButton(forAppKitButtonNumber: buttonNumber) else {
            return false
        }

        if pressed {
            guard MacPointerPolicy.isOverPicture(
                point,
                in: viewSize,
                videoSize: videoSize,
                scalingMode: scalingMode,
                isFlipped: isFlipped
            ),
                  let mapped = MacPointerPolicy.position(
                      of: point,
                      in: viewSize,
                      videoSize: videoSize,
                      mode: mode,
                      scalingMode: scalingMode,
                      isFlipped: isFlipped
                  ) else {
                return false
            }
            sink.sendMousePosition(
                x: mapped.x,
                y: mapped.y,
                referenceWidth: mapped.referenceWidth,
                referenceHeight: mapped.referenceHeight
            )
            heldMouseButtons.insert(button)
            sink.sendMouseButton(action: CChar(BUTTON_ACTION_PRESS), button: button)
            return true
        }

        // Release drags that started over the picture even if the pointer moved onto a bar.
        guard heldMouseButtons.remove(button) != nil else {
            return false
        }
        if let mapped = MacPointerPolicy.position(
            of: point,
            in: viewSize,
            videoSize: videoSize,
            mode: mode,
            scalingMode: scalingMode,
            isFlipped: isFlipped
        ) {
            sink.sendMousePosition(
                x: mapped.x,
                y: mapped.y,
                referenceWidth: mapped.referenceWidth,
                referenceHeight: mapped.referenceHeight
            )
        }
        sink.sendMouseButton(action: CChar(BUTTON_ACTION_RELEASE), button: button)
        return true
    }

    func handleAbsoluteScroll(
        deltaX: CGFloat,
        deltaY: CGFloat,
        precise: Bool,
        at point: CGPoint,
        in viewSize: CGSize,
        videoSize: CGSize,
        scalingMode: VideoScalingMode = .fit,
        isWindowKey: Bool = true,
        isFlipped: Bool = false
    ) -> Bool {
        guard pointerMode(isWindowKey: isWindowKey) == .absolute,
              MacPointerPolicy.isOverPicture(
                  point,
                  in: viewSize,
                  videoSize: videoSize,
                  scalingMode: scalingMode,
                  isFlipped: isFlipped
              ) else {
            return false
        }
        sendScroll(deltaX: deltaX, deltaY: deltaY, precise: precise)
        return true
    }

    private func sendScroll(deltaX: CGFloat, deltaY: CGFloat, precise: Bool) {
        let scale: CGFloat = precise ? 10.0 : 120.0
        let v = Int16(clamping: Int((deltaY * scale).rounded()))
        let h = Int16(clamping: Int((-deltaX * scale).rounded()))
        if v != 0 || h != 0 {
            sink.sendScroll(vertical: v, horizontal: h)
        }
    }

    private func flushHeldInputs() {
        let keysToRelease = heldKeys.sorted { $0.key < $1.key }
        heldKeys.removeAll()
        activeModifiers = 0
        releaseChordHeld = false
        for (_, mapped) in keysToRelease {
            let mods: CChar = mapped.isExtended ? CChar(MODIFIER_EXTENDED) : 0
            sink.sendKey(vk: mapped.vk, action: CChar(KEY_ACTION_UP), modifiers: mods, flags: mapped.flags)
        }

        let buttonsToRelease = heldMouseButtons.sorted()
        heldMouseButtons.removeAll()
        for button in buttonsToRelease {
            sink.sendMouseButton(action: CChar(BUTTON_ACTION_RELEASE), button: button)
        }
    }
}
