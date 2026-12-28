import Foundation
import GameController

public struct MappedHardwareKey: Equatable, Sendable {
    public let vk: UInt16
    public let isExtended: Bool
    public let flags: CChar

    public init(vk: UInt16, isExtended: Bool = false, flags: CChar = 0) {
        self.vk = vk
        self.isExtended = isExtended
        self.flags = flags
    }
}

public final class HardwareKeyboardMouseInput: @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [NSObjectProtocol] = []
    private var isActive = false
    private var modifiers: CChar = 0
    private var capture = StreamKeyboardCapture()
    private var heldKeys: [GCKeyCode: HeldKey] = [:]
    private var heldButtons: Set<Int32> = []
    private let pointerState: StreamPointerState

    public init(pointerState: StreamPointerState = .shared) {
        self.pointerState = pointerState
    }

    private struct HeldKey {
        let vk: Int16
        let extended: Bool
        let flags: CChar
    }

    /// Called on the main queue when Ctrl+Option+Shift hands input back to the ipad or takes it again.
    public var onCaptureChange: (@Sendable (Bool) -> Void)?

    public func start() {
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

    public func stop() {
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

    public func setCaptured(_ captured: Bool) {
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
                LiSendKeyboardEvent2(
                    key.vk,
                    CChar(KEY_ACTION_UP),
                    key.extended ? CChar(MODIFIER_EXTENDED) : 0,
                    key.flags
                )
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
                LiSendKeyboardEvent2(
                    key.vk,
                    CChar(KEY_ACTION_UP),
                    key.extended ? CChar(MODIFIER_EXTENDED) : 0,
                    key.flags
                )
            }
            for button in buttons {
                LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), button)
            }
            announceCapture(false)
        case .forward:
            // an up for a key the host never saw go down, like a combo key lifted after capture came back
            guard let mapped = Self.mappedKey(for: code), pressed || heldKeys[code] != nil else {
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
            let signed = Int16(bitPattern: mapped.vk)
            if pressed {
                heldKeys[code] = HeldKey(vk: signed, extended: mapped.isExtended, flags: mapped.flags)
            } else {
                heldKeys[code] = nil
            }
            var effectiveMods = modifiers
            lock.unlock()
            if mapped.isExtended {
                effectiveMods |= CChar(MODIFIER_EXTENDED)
            }
            LiSendKeyboardEvent2(signed, CChar(pressed ? KEY_ACTION_DOWN : KEY_ACTION_UP), effectiveMods, mapped.flags)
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

    public static func win32VirtualKey(for code: GCKeyCode) -> (UInt16, Bool)? {
        mappedKey(for: code).map { ($0.vk, $0.isExtended) }
    }

    public static func mappedKey(for code: GCKeyCode) -> MappedHardwareKey? {
        let nonNormalized = CChar(SS_KBE_FLAG_NON_NORMALIZED)
        switch code {
        case .keyA: return MappedHardwareKey(vk: 0x41)
        case .keyB: return MappedHardwareKey(vk: 0x42)
        case .keyC: return MappedHardwareKey(vk: 0x43)
        case .keyD: return MappedHardwareKey(vk: 0x44)
        case .keyE: return MappedHardwareKey(vk: 0x45)
        case .keyF: return MappedHardwareKey(vk: 0x46)
        case .keyG: return MappedHardwareKey(vk: 0x47)
        case .keyH: return MappedHardwareKey(vk: 0x48)
        case .keyI: return MappedHardwareKey(vk: 0x49)
        case .keyJ: return MappedHardwareKey(vk: 0x4A)
        case .keyK: return MappedHardwareKey(vk: 0x4B)
        case .keyL: return MappedHardwareKey(vk: 0x4C)
        case .keyM: return MappedHardwareKey(vk: 0x4D)
        case .keyN: return MappedHardwareKey(vk: 0x4E)
        case .keyO: return MappedHardwareKey(vk: 0x4F)
        case .keyP: return MappedHardwareKey(vk: 0x50)
        case .keyQ: return MappedHardwareKey(vk: 0x51)
        case .keyR: return MappedHardwareKey(vk: 0x52)
        case .keyS: return MappedHardwareKey(vk: 0x53)
        case .keyT: return MappedHardwareKey(vk: 0x54)
        case .keyU: return MappedHardwareKey(vk: 0x55)
        case .keyV: return MappedHardwareKey(vk: 0x56)
        case .keyW: return MappedHardwareKey(vk: 0x57)
        case .keyX: return MappedHardwareKey(vk: 0x58)
        case .keyY: return MappedHardwareKey(vk: 0x59)
        case .keyZ: return MappedHardwareKey(vk: 0x5A)
        case .zero: return MappedHardwareKey(vk: 0x30)
        case .one: return MappedHardwareKey(vk: 0x31)
        case .two: return MappedHardwareKey(vk: 0x32)
        case .three: return MappedHardwareKey(vk: 0x33)
        case .four: return MappedHardwareKey(vk: 0x34)
        case .five: return MappedHardwareKey(vk: 0x35)
        case .six: return MappedHardwareKey(vk: 0x36)
        case .seven: return MappedHardwareKey(vk: 0x37)
        case .eight: return MappedHardwareKey(vk: 0x38)
        case .nine: return MappedHardwareKey(vk: 0x39)
        case .returnOrEnter: return MappedHardwareKey(vk: 0x0D)
        case .escape: return MappedHardwareKey(vk: 0x1B)
        case .deleteOrBackspace: return MappedHardwareKey(vk: 0x08)
        case .tab: return MappedHardwareKey(vk: 0x09)
        case .spacebar: return MappedHardwareKey(vk: 0x20)
        case .hyphen: return MappedHardwareKey(vk: 0xBD)
        case .equalSign: return MappedHardwareKey(vk: 0xBB)
        case .openBracket: return MappedHardwareKey(vk: 0xDB)
        case .closeBracket: return MappedHardwareKey(vk: 0xDD)
        case .backslash, .nonUSPound: return MappedHardwareKey(vk: 0xDC)
        case .semicolon: return MappedHardwareKey(vk: 0xBA)
        case .quote: return MappedHardwareKey(vk: 0xDE)
        case .graveAccentAndTilde: return MappedHardwareKey(vk: 0xC0)
        case .comma: return MappedHardwareKey(vk: 0xBC)
        case .period: return MappedHardwareKey(vk: 0xBE)
        case .slash: return MappedHardwareKey(vk: 0xBF)
        case .nonUSBackslash: return MappedHardwareKey(vk: 0xE2)
        // JIS Ro (HID 0x87) and Yen (HID 0x89) have no US scancode equivalent, so keep Sunshine from remapping them.
        case .international1: return MappedHardwareKey(vk: 0xE2, flags: nonNormalized)
        case .international2: return MappedHardwareKey(vk: 0xF2)
        case .international3: return MappedHardwareKey(vk: 0xDC, flags: nonNormalized)
        case .international4, .LANG1: return MappedHardwareKey(vk: 0x1C)
        case .international5, .LANG2: return MappedHardwareKey(vk: 0x1D)
        case .capsLock: return MappedHardwareKey(vk: 0x14)
        case .F1: return MappedHardwareKey(vk: 0x70)
        case .F2: return MappedHardwareKey(vk: 0x71)
        case .F3: return MappedHardwareKey(vk: 0x72)
        case .F4: return MappedHardwareKey(vk: 0x73)
        case .F5: return MappedHardwareKey(vk: 0x74)
        case .F6: return MappedHardwareKey(vk: 0x75)
        case .F7: return MappedHardwareKey(vk: 0x76)
        case .F8: return MappedHardwareKey(vk: 0x77)
        case .F9: return MappedHardwareKey(vk: 0x78)
        case .F10: return MappedHardwareKey(vk: 0x79)
        case .F11: return MappedHardwareKey(vk: 0x7A)
        case .F12: return MappedHardwareKey(vk: 0x7B)
        case .F13: return MappedHardwareKey(vk: 0x7C)
        case .F14: return MappedHardwareKey(vk: 0x7D)
        case .F15: return MappedHardwareKey(vk: 0x7E)
        case .F16: return MappedHardwareKey(vk: 0x7F)
        case .F17: return MappedHardwareKey(vk: 0x80)
        case .F18: return MappedHardwareKey(vk: 0x81)
        case .F19: return MappedHardwareKey(vk: 0x82)
        case .F20: return MappedHardwareKey(vk: 0x83)
        case .printScreen: return MappedHardwareKey(vk: 0x2C, isExtended: true)
        case .scrollLock: return MappedHardwareKey(vk: 0x91)
        case .pause: return MappedHardwareKey(vk: 0x13)
        case .keypadNumLock: return MappedHardwareKey(vk: 0x90, isExtended: true)
        case .keypadSlash: return MappedHardwareKey(vk: 0x6F, isExtended: true)
        case .keypadAsterisk: return MappedHardwareKey(vk: 0x6A)
        case .keypadHyphen: return MappedHardwareKey(vk: 0x6D)
        case .keypadPlus: return MappedHardwareKey(vk: 0x6B)
        case .keypadEnter: return MappedHardwareKey(vk: 0x0D, isExtended: true)
        case .keypad0: return MappedHardwareKey(vk: 0x60)
        case .keypad1: return MappedHardwareKey(vk: 0x61)
        case .keypad2: return MappedHardwareKey(vk: 0x62)
        case .keypad3: return MappedHardwareKey(vk: 0x63)
        case .keypad4: return MappedHardwareKey(vk: 0x64)
        case .keypad5: return MappedHardwareKey(vk: 0x65)
        case .keypad6: return MappedHardwareKey(vk: 0x66)
        case .keypad7: return MappedHardwareKey(vk: 0x67)
        case .keypad8: return MappedHardwareKey(vk: 0x68)
        case .keypad9: return MappedHardwareKey(vk: 0x69)
        case .keypadPeriod: return MappedHardwareKey(vk: 0x6E)
        case .insert: return MappedHardwareKey(vk: 0x2D, isExtended: true)
        case .home: return MappedHardwareKey(vk: 0x24, isExtended: true)
        case .pageUp: return MappedHardwareKey(vk: 0x21, isExtended: true)
        case .deleteForward: return MappedHardwareKey(vk: 0x2E, isExtended: true)
        case .end: return MappedHardwareKey(vk: 0x23, isExtended: true)
        case .pageDown: return MappedHardwareKey(vk: 0x22, isExtended: true)
        case .rightArrow: return MappedHardwareKey(vk: 0x27, isExtended: true)
        case .leftArrow: return MappedHardwareKey(vk: 0x25, isExtended: true)
        case .downArrow: return MappedHardwareKey(vk: 0x28, isExtended: true)
        case .upArrow: return MappedHardwareKey(vk: 0x26, isExtended: true)
        case .leftControl: return MappedHardwareKey(vk: 0xA2)
        case .leftShift: return MappedHardwareKey(vk: 0xA0)
        case .leftAlt: return MappedHardwareKey(vk: 0xA4)
        case .leftGUI: return MappedHardwareKey(vk: 0x5B, isExtended: true)
        case .rightControl: return MappedHardwareKey(vk: 0xA3, isExtended: true)
        case .rightShift: return MappedHardwareKey(vk: 0xA1)
        case .rightAlt: return MappedHardwareKey(vk: 0xA5, isExtended: true)
        case .rightGUI: return MappedHardwareKey(vk: 0x5C, isExtended: true)
        default: return nil
        }
    }
}
