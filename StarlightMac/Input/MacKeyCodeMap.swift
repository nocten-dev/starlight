import AppKit
import StarlightCore

struct MacMappedKey: Equatable, Sendable {
    let vk: Int16
    let isExtended: Bool
    let modifierBit: CChar
    let flags: CChar

    init(vk: Int16, isExtended: Bool = false, modifierBit: CChar = 0, flags: CChar = 0) {
        self.vk = vk
        self.isExtended = isExtended
        self.modifierBit = modifierBit
        self.flags = flags
    }
}

enum MacKeyCodeMap {
    static let releaseChord: NSEvent.ModifierFlags = [.control, .option, .shift]

    static func isReleaseChord(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection([.control, .option, .shift]).contains(releaseChord)
    }

    static func mouseButton(forAppKitButtonNumber number: Int) -> Int32? {
        switch number {
        case 0: return BUTTON_LEFT
        case 1: return BUTTON_RIGHT
        case 2: return BUTTON_MIDDLE
        case 3: return BUTTON_X1
        case 4: return BUTTON_X2
        default: return nil
        }
    }

    static func modifierBit(for flags: NSEvent.ModifierFlags) -> CChar {
        var mask: CChar = 0
        if flags.contains(.shift) { mask |= CChar(MODIFIER_SHIFT) }
        if flags.contains(.control) { mask |= CChar(MODIFIER_CTRL) }
        if flags.contains(.option) { mask |= CChar(MODIFIER_ALT) }
        if flags.contains(.command) { mask |= CChar(MODIFIER_META) }
        return mask
    }

    static func modifierFlag(forKeyCode keyCode: UInt16) -> NSEvent.ModifierFlags? {
        switch keyCode {
        case 0x38, 0x3C: return .shift
        case 0x3B, 0x3E: return .control
        case 0x3A, 0x3D: return .option
        case 0x37, 0x36: return .command
        case 0x39: return .capsLock
        default: return nil
        }
    }

    static func map(keyCode: UInt16) -> MacMappedKey? {
        table[keyCode]
    }

    // Hardware key codes from Carbon/HIToolbox Events.h (kVK_*) mapped to Win32 VK codes.
    private static let table: [UInt16: MacMappedKey] = [
        // Letters
        0x00: MacMappedKey(vk: 0x41), // A
        0x0B: MacMappedKey(vk: 0x42), // B
        0x08: MacMappedKey(vk: 0x43), // C
        0x02: MacMappedKey(vk: 0x44), // D
        0x0E: MacMappedKey(vk: 0x45), // E
        0x03: MacMappedKey(vk: 0x46), // F
        0x05: MacMappedKey(vk: 0x47), // G
        0x04: MacMappedKey(vk: 0x48), // H
        0x22: MacMappedKey(vk: 0x49), // I
        0x26: MacMappedKey(vk: 0x4A), // J
        0x28: MacMappedKey(vk: 0x4B), // K
        0x25: MacMappedKey(vk: 0x4C), // L
        0x2E: MacMappedKey(vk: 0x4D), // M
        0x2D: MacMappedKey(vk: 0x4E), // N
        0x1F: MacMappedKey(vk: 0x4F), // O
        0x23: MacMappedKey(vk: 0x50), // P
        0x0C: MacMappedKey(vk: 0x51), // Q
        0x0F: MacMappedKey(vk: 0x52), // R
        0x01: MacMappedKey(vk: 0x53), // S
        0x11: MacMappedKey(vk: 0x54), // T
        0x20: MacMappedKey(vk: 0x55), // U
        0x09: MacMappedKey(vk: 0x56), // V
        0x0D: MacMappedKey(vk: 0x57), // W
        0x07: MacMappedKey(vk: 0x58), // X
        0x10: MacMappedKey(vk: 0x59), // Y
        0x06: MacMappedKey(vk: 0x5A), // Z

        // Top-row digits
        0x1D: MacMappedKey(vk: 0x30), // 0
        0x12: MacMappedKey(vk: 0x31), // 1
        0x13: MacMappedKey(vk: 0x32), // 2
        0x14: MacMappedKey(vk: 0x33), // 3
        0x15: MacMappedKey(vk: 0x34), // 4
        0x17: MacMappedKey(vk: 0x35), // 5
        0x16: MacMappedKey(vk: 0x36), // 6
        0x1A: MacMappedKey(vk: 0x37), // 7
        0x1C: MacMappedKey(vk: 0x38), // 8
        0x19: MacMappedKey(vk: 0x39), // 9

        // Punctuation and symbols
        0x1B: MacMappedKey(vk: 0xBD), // Minus
        0x18: MacMappedKey(vk: 0xBB), // Equal
        0x21: MacMappedKey(vk: 0xDB), // LeftBracket
        0x1E: MacMappedKey(vk: 0xDD), // RightBracket
        0x2A: MacMappedKey(vk: 0xDC), // Backslash
        0x29: MacMappedKey(vk: 0xBA), // Semicolon
        0x27: MacMappedKey(vk: 0xDE), // Quote
        0x32: MacMappedKey(vk: 0xC0), // Grave
        0x2B: MacMappedKey(vk: 0xBC), // Comma
        0x2F: MacMappedKey(vk: 0xBE), // Period
        0x2C: MacMappedKey(vk: 0xBF), // Slash
        0x0A: MacMappedKey(vk: 0xE2), // ISO Section -> VK_OEM_102

        // JIS keys (Yen and Ro have no US scancode, so pass SS_KBE_FLAG_NON_NORMALIZED)
        0x5D: MacMappedKey(vk: 0xDC, flags: CChar(SS_KBE_FLAG_NON_NORMALIZED)), // kVK_JIS_Yen -> VK_OEM_5
        0x5E: MacMappedKey(vk: 0xE2, flags: CChar(SS_KBE_FLAG_NON_NORMALIZED)), // JIS Ro (0x5E) -> VK_OEM_102
        0x5F: MacMappedKey(vk: 0x6C), // kVK_JIS_KeypadComma -> VK_SEPARATOR
        0x66: MacMappedKey(vk: 0x1D), // kVK_JIS_Eisu -> VK_NONCONVERT
        0x68: MacMappedKey(vk: 0x1C), // kVK_JIS_Kana -> VK_CONVERT

        // Control and navigation
        0x24: MacMappedKey(vk: 0x0D), // Return
        0x30: MacMappedKey(vk: 0x09), // Tab
        0x31: MacMappedKey(vk: 0x20), // Space
        0x33: MacMappedKey(vk: 0x08), // Backspace (kVK_Delete)
        0x35: MacMappedKey(vk: 0x1B), // Escape
        0x39: MacMappedKey(vk: 0x14), // CapsLock
        0x6E: MacMappedKey(vk: 0x5D, isExtended: true), // ContextualMenu -> VK_APPS
        0x72: MacMappedKey(vk: 0x2D, isExtended: true), // Help -> VK_INSERT
        0x73: MacMappedKey(vk: 0x24, isExtended: true), // Home
        0x74: MacMappedKey(vk: 0x21, isExtended: true), // PageUp
        0x75: MacMappedKey(vk: 0x2E, isExtended: true), // ForwardDelete -> VK_DELETE
        0x77: MacMappedKey(vk: 0x23, isExtended: true), // End
        0x79: MacMappedKey(vk: 0x22, isExtended: true), // PageDown
        0x7B: MacMappedKey(vk: 0x25, isExtended: true), // LeftArrow
        0x7C: MacMappedKey(vk: 0x27, isExtended: true), // RightArrow
        0x7D: MacMappedKey(vk: 0x28, isExtended: true), // DownArrow
        0x7E: MacMappedKey(vk: 0x26, isExtended: true), // UpArrow

        // Function keys
        0x7A: MacMappedKey(vk: 0x70), // F1
        0x78: MacMappedKey(vk: 0x71), // F2
        0x63: MacMappedKey(vk: 0x72), // F3
        0x76: MacMappedKey(vk: 0x73), // F4
        0x60: MacMappedKey(vk: 0x74), // F5
        0x61: MacMappedKey(vk: 0x75), // F6
        0x62: MacMappedKey(vk: 0x76), // F7
        0x64: MacMappedKey(vk: 0x77), // F8
        0x65: MacMappedKey(vk: 0x78), // F9
        0x6D: MacMappedKey(vk: 0x79), // F10
        0x67: MacMappedKey(vk: 0x7A), // F11
        0x6F: MacMappedKey(vk: 0x7B), // F12
        0x69: MacMappedKey(vk: 0x7C), // F13
        0x6B: MacMappedKey(vk: 0x7D), // F14
        0x71: MacMappedKey(vk: 0x7E), // F15
        0x6A: MacMappedKey(vk: 0x7F), // F16
        0x40: MacMappedKey(vk: 0x80), // F17
        0x4F: MacMappedKey(vk: 0x81), // F18
        0x50: MacMappedKey(vk: 0x82), // F19
        0x5A: MacMappedKey(vk: 0x83), // F20

        // Numpad
        0x52: MacMappedKey(vk: 0x60), // Keypad0
        0x53: MacMappedKey(vk: 0x61), // Keypad1
        0x54: MacMappedKey(vk: 0x62), // Keypad2
        0x55: MacMappedKey(vk: 0x63), // Keypad3
        0x56: MacMappedKey(vk: 0x64), // Keypad4
        0x57: MacMappedKey(vk: 0x65), // Keypad5
        0x58: MacMappedKey(vk: 0x66), // Keypad6
        0x59: MacMappedKey(vk: 0x67), // Keypad7
        0x5B: MacMappedKey(vk: 0x68), // Keypad8
        0x5C: MacMappedKey(vk: 0x69), // Keypad9
        0x41: MacMappedKey(vk: 0x6E), // KeypadDecimal
        0x43: MacMappedKey(vk: 0x6A), // KeypadMultiply
        0x45: MacMappedKey(vk: 0x6B), // KeypadPlus
        0x47: MacMappedKey(vk: 0x90), // KeypadClear -> VK_NUMLOCK
        0x4B: MacMappedKey(vk: 0x6F, isExtended: true), // KeypadDivide
        0x4C: MacMappedKey(vk: 0x0D, isExtended: true), // KeypadEnter
        0x4E: MacMappedKey(vk: 0x6D), // KeypadMinus
        0x51: MacMappedKey(vk: 0xBB), // KeypadEquals

        // Modifiers (Command maps to host Windows key)
        0x38: MacMappedKey(vk: 0xA0, modifierBit: CChar(MODIFIER_SHIFT)), // Left Shift
        0x3C: MacMappedKey(vk: 0xA1, modifierBit: CChar(MODIFIER_SHIFT)), // Right Shift
        0x3B: MacMappedKey(vk: 0xA2, modifierBit: CChar(MODIFIER_CTRL)), // Left Control
        0x3E: MacMappedKey(vk: 0xA3, isExtended: true, modifierBit: CChar(MODIFIER_CTRL)), // Right Control
        0x3A: MacMappedKey(vk: 0xA4, modifierBit: CChar(MODIFIER_ALT)), // Left Option -> Left Alt
        0x3D: MacMappedKey(vk: 0xA5, isExtended: true, modifierBit: CChar(MODIFIER_ALT)), // Right Option -> Right Alt
        0x37: MacMappedKey(vk: 0x5B, isExtended: true, modifierBit: CChar(MODIFIER_META)), // Left Command -> Left Win
        0x36: MacMappedKey(vk: 0x5C, isExtended: true, modifierBit: CChar(MODIFIER_META)) // Right Command -> Right Win
    ]
}
