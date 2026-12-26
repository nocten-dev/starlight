import Foundation
import GameController

final class HardwareKeyboardMouseInput: @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [NSObjectProtocol] = []
    private var isActive = false
    private var modifiers: CChar = 0
    private var capture = StreamKeyboardCapture()
    private var heldKeys: [GCKeyCode: HeldKey] = [:]
    private var heldButtons: Set<Int32> = []
    private let pointerState: StreamPointerState

    init(pointerState: StreamPointerState = .shared) {
        self.pointerState = pointerState
    }

    private struct HeldKey {
        let vk: Int16
        let extended: Bool
    }

    /// Called on the main queue when Ctrl+Option+Shift hands input back to the ipad or takes it again.
    var onCaptureChange: (@Sendable (Bool) -> Void)?

    func start() {
        lock.lock()
        guard !isActive else {
            lock.unlock()
            return
        }
        isActive = true
        modifiers = 0
        capture.reset()
        pointerState.setCaptured(true)
        heldKeys.removeAll()
        heldButtons.removeAll()
        lock.unlock()

        let center = NotificationCenter.default
        let kbConnect = center.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] _ in
            self?.attachKeyboard()
        }
        let mouseConnect = center.addObserver(forName: .GCMouseDidConnect, object: nil, queue: .main) { [weak self] _ in
            self?.attachMouse()
        }

        lock.lock()
        tokens = [kbConnect, mouseConnect]
        lock.unlock()

        attachKeyboard()
        attachMouse()
    }

    func stop() {
        lock.lock()
        guard isActive else {
            lock.unlock()
            return
        }
        isActive = false
        let existing = tokens
        tokens.removeAll()
        modifiers = 0
        capture.reset()
        pointerState.setCaptured(true)
        heldKeys.removeAll()
        heldButtons.removeAll()
        lock.unlock()

        for token in existing {
            NotificationCenter.default.removeObserver(token)
        }
        GCKeyboard.coalesced?.keyboardInput?.keyChangedHandler = nil
        for mouse in GCMouse.mice() {
            if let mouseInput = mouse.mouseInput {
                mouseInput.mouseMovedHandler = nil
                mouseInput.leftButton.pressedChangedHandler = nil
                mouseInput.rightButton?.pressedChangedHandler = nil
                mouseInput.middleButton?.pressedChangedHandler = nil
                mouseInput.scroll.valueChangedHandler = nil
                for aux in mouseInput.auxiliaryButtons ?? [] {
                    aux.pressedChangedHandler = nil
                }
            }
        }
    }

    private func attachKeyboard() {
        guard let keyboardInput = GCKeyboard.coalesced?.keyboardInput else { return }
        keyboardInput.keyChangedHandler = { [weak self] _, _, keyCode, pressed in
            self?.handleKey(code: keyCode, pressed: pressed)
        }
    }

    private func attachMouse() {
        guard let mouseInput = (GCMouse.current ?? GCMouse.mice().first)?.mouseInput else { return }

        mouseInput.mouseMovedHandler = { [weak self] _, deltaX, deltaY in
            guard let self, pointerState.mode == .relative else { return }
            let dx = Int16(clamping: Int(deltaX.rounded()))
            let dy = Int16(clamping: Int((-deltaY).rounded()))
            if dx != 0 || dy != 0 {
                LiSendMouseMoveEvent(dx, dy)
            }
        }

        mouseInput.leftButton.pressedChangedHandler = { [weak self] _, _, pressed in
            self?.sendButton(BUTTON_LEFT, pressed: pressed)
        }
        mouseInput.rightButton?.pressedChangedHandler = { [weak self] _, _, pressed in
            self?.sendButton(BUTTON_RIGHT, pressed: pressed)
        }
        mouseInput.middleButton?.pressedChangedHandler = { [weak self] _, _, pressed in
            self?.sendButton(BUTTON_MIDDLE, pressed: pressed)
        }
        if let aux = mouseInput.auxiliaryButtons {
            if aux.indices.contains(0) {
                aux[0].pressedChangedHandler = { [weak self] _, _, pressed in
                    self?.sendButton(BUTTON_X1, pressed: pressed)
                }
            }
            if aux.indices.contains(1) {
                aux[1].pressedChangedHandler = { [weak self] _, _, pressed in
                    self?.sendButton(BUTTON_X2, pressed: pressed)
                }
            }
        }

        mouseInput.scroll.valueChangedHandler = { [weak self] _, xValue, yValue in
            guard self?.isCaptured == true else { return }
            if abs(yValue) > 0.01 {
                LiSendHighResScrollEvent(Int16(clamping: Int((yValue * 120.0).rounded())))
            }
            if abs(xValue) > 0.01 {
                LiSendHighResHScrollEvent(Int16(clamping: Int((xValue * 120.0).rounded())))
            }
        }
    }

    private var isCaptured: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isActive && capture.isCaptured
    }

    func setCaptured(_ captured: Bool) {
        lock.lock()
        guard isActive, let action = capture.setCaptured(captured) else {
            lock.unlock()
            return
        }
        switch action {
        case .recapture:
            pointerState.setCaptured(true)
            lock.unlock()
            announceCapture(true)
        case .release:
            pointerState.setCaptured(false)
            let keys = heldKeys
            let buttons = heldButtons
            heldKeys.removeAll()
            heldButtons.removeAll()
            modifiers = 0
            lock.unlock()
            for (_, key) in keys {
                LiSendKeyboardEvent(key.vk, CChar(KEY_ACTION_UP), key.extended ? CChar(MODIFIER_EXTENDED) : 0)
            }
            for button in buttons {
                LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), button)
            }
            announceCapture(false)
        case .forward, .drop:
            lock.unlock()
        }
    }
    private func sendButton(_ button: Int32, pressed: Bool) {
        lock.lock()
        let send = isActive && capture.isCaptured
        if send {
            if pressed {
                heldButtons.insert(button)
            } else if heldButtons.remove(button) == nil {
                lock.unlock()
                return
            }
        }
        lock.unlock()
        guard send else { return }
        LiSendMouseButtonEvent(CChar(pressed ? BUTTON_ACTION_PRESS : BUTTON_ACTION_RELEASE), button)
    }

    private func handleKey(code: GCKeyCode, pressed: Bool) {
        lock.lock()
        guard isActive else {
            lock.unlock()
            return
        }
        let action = capture.key(chord: Self.chordKey(for: code), pressed: pressed)
        switch action {
        case .drop:
            lock.unlock()
        case .recapture:
            pointerState.setCaptured(true)
            lock.unlock()
            announceCapture(true)
        case .release:
            pointerState.setCaptured(false)
            let keys = heldKeys
            let buttons = heldButtons
            heldKeys.removeAll()
            heldButtons.removeAll()
            modifiers = 0
            lock.unlock()
            for (_, key) in keys {
                LiSendKeyboardEvent(key.vk, CChar(KEY_ACTION_UP), key.extended ? CChar(MODIFIER_EXTENDED) : 0)
            }
            for button in buttons {
                LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), button)
            }
            announceCapture(false)
        case .forward:
            // an up for a key the host never saw go down, like a combo key lifted after capture came back
            guard let (vk, isExtended) = Self.win32VirtualKey(for: code), pressed || heldKeys[code] != nil else {
                lock.unlock()
                return
            }
            if let modBit = Self.modifierBit(for: code) {
                if pressed {
                    modifiers |= modBit
                } else {
                    modifiers &= ~modBit
                }
            }
            let signed = Int16(bitPattern: vk)
            if pressed {
                heldKeys[code] = HeldKey(vk: signed, extended: isExtended)
            } else {
                heldKeys[code] = nil
            }
            var effectiveMods = modifiers
            lock.unlock()
            if isExtended {
                effectiveMods |= CChar(MODIFIER_EXTENDED)
            }
            LiSendKeyboardEvent(signed, CChar(pressed ? KEY_ACTION_DOWN : KEY_ACTION_UP), effectiveMods)
        }
    }

    private func announceCapture(_ captured: Bool) {
        let callback = onCaptureChange
        DispatchQueue.main.async { callback?(captured) }
    }

    private static func chordKey(for code: GCKeyCode) -> ReleaseChordKey? {
        switch code {
        case .leftControl, .rightControl: return .control
        case .leftAlt, .rightAlt: return .option
        case .leftShift, .rightShift: return .shift
        default: return nil
        }
    }

    private static func modifierBit(for code: GCKeyCode) -> CChar? {
        switch code {
        case .leftShift, .rightShift: return CChar(MODIFIER_SHIFT)
        case .leftControl, .rightControl: return CChar(MODIFIER_CTRL)
        case .leftAlt, .rightAlt: return CChar(MODIFIER_ALT)
        case .leftGUI, .rightGUI: return CChar(MODIFIER_META)
        default: return nil
        }
    }

    static func win32VirtualKey(for code: GCKeyCode) -> (UInt16, Bool)? {
        switch code {
        case .keyA: return (0x41, false)
        case .keyB: return (0x42, false)
        case .keyC: return (0x43, false)
        case .keyD: return (0x44, false)
        case .keyE: return (0x45, false)
        case .keyF: return (0x46, false)
        case .keyG: return (0x47, false)
        case .keyH: return (0x48, false)
        case .keyI: return (0x49, false)
        case .keyJ: return (0x4A, false)
        case .keyK: return (0x4B, false)
        case .keyL: return (0x4C, false)
        case .keyM: return (0x4D, false)
        case .keyN: return (0x4E, false)
        case .keyO: return (0x4F, false)
        case .keyP: return (0x50, false)
        case .keyQ: return (0x51, false)
        case .keyR: return (0x52, false)
        case .keyS: return (0x53, false)
        case .keyT: return (0x54, false)
        case .keyU: return (0x55, false)
        case .keyV: return (0x56, false)
        case .keyW: return (0x57, false)
        case .keyX: return (0x58, false)
        case .keyY: return (0x59, false)
        case .keyZ: return (0x5A, false)
        case .zero: return (0x30, false)
        case .one: return (0x31, false)
        case .two: return (0x32, false)
        case .three: return (0x33, false)
        case .four: return (0x34, false)
        case .five: return (0x35, false)
        case .six: return (0x36, false)
        case .seven: return (0x37, false)
        case .eight: return (0x38, false)
        case .nine: return (0x39, false)
        case .returnOrEnter: return (0x0D, false)
        case .escape: return (0x1B, false)
        case .deleteOrBackspace: return (0x08, false)
        case .tab: return (0x09, false)
        case .spacebar: return (0x20, false)
        case .hyphen: return (0xBD, false)
        case .equalSign: return (0xBB, false)
        case .openBracket: return (0xDB, false)
        case .closeBracket: return (0xDD, false)
        case .backslash: return (0xDC, false)
        case .semicolon: return (0xBA, false)
        case .quote: return (0xDE, false)
        case .graveAccentAndTilde: return (0xC0, false)
        case .comma: return (0xBC, false)
        case .period: return (0xBE, false)
        case .slash: return (0xBF, false)
        case .capsLock: return (0x14, false)
        case .F1: return (0x70, false)
        case .F2: return (0x71, false)
        case .F3: return (0x72, false)
        case .F4: return (0x73, false)
        case .F5: return (0x74, false)
        case .F6: return (0x75, false)
        case .F7: return (0x76, false)
        case .F8: return (0x77, false)
        case .F9: return (0x78, false)
        case .F10: return (0x79, false)
        case .F11: return (0x7A, false)
        case .F12: return (0x7B, false)
        case .F13: return (0x7C, false)
        case .F14: return (0x7D, false)
        case .F15: return (0x7E, false)
        case .F16: return (0x7F, false)
        case .F17: return (0x80, false)
        case .F18: return (0x81, false)
        case .F19: return (0x82, false)
        case .F20: return (0x83, false)
        case .printScreen: return (0x2C, true)
        case .scrollLock: return (0x91, false)
        case .pause: return (0x13, false)
        case .keypadNumLock: return (0x90, true)
        case .keypadSlash: return (0x6F, true)
        case .keypadAsterisk: return (0x6A, false)
        case .keypadHyphen: return (0x6D, false)
        case .keypadPlus: return (0x6B, false)
        case .keypadEnter: return (0x0D, true)
        case .keypad0: return (0x60, false)
        case .keypad1: return (0x61, false)
        case .keypad2: return (0x62, false)
        case .keypad3: return (0x63, false)
        case .keypad4: return (0x64, false)
        case .keypad5: return (0x65, false)
        case .keypad6: return (0x66, false)
        case .keypad7: return (0x67, false)
        case .keypad8: return (0x68, false)
        case .keypad9: return (0x69, false)
        case .keypadPeriod: return (0x6E, false)
        case .insert: return (0x2D, true)
        case .home: return (0x24, true)
        case .pageUp: return (0x21, true)
        case .deleteForward: return (0x2E, true)
        case .end: return (0x23, true)
        case .pageDown: return (0x22, true)
        case .rightArrow: return (0x27, true)
        case .leftArrow: return (0x25, true)
        case .downArrow: return (0x28, true)
        case .upArrow: return (0x26, true)
        case .leftControl: return (0xA2, false)
        case .leftShift: return (0xA0, false)
        case .leftAlt: return (0xA4, false)
        case .leftGUI: return (0x5B, true)
        case .rightControl: return (0xA3, true)
        case .rightShift: return (0xA1, false)
        case .rightAlt: return (0xA5, true)
        case .rightGUI: return (0x5C, true)
        default: return nil
        }
    }
}
