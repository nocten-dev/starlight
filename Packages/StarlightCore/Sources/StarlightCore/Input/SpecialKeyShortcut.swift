import Foundation

public enum SpecialKeyShortcut: Equatable, Sendable {
    case escape
    case windows
    case altTab
    case ctrlAltDelete
    case functionKey(Int)

    public struct KeyStroke: Equatable, Sendable {
        public let vk: Int16
        public let action: CChar
        public let modifiers: CChar

        public init(vk: Int16, action: CChar, modifiers: CChar) {
            self.vk = vk
            self.action = action
            self.modifiers = modifiers
        }
    }

    public var title: String {
        switch self {
        case .escape: return "Esc"
        case .windows: return "Win"
        case .altTab: return "Alt + Tab"
        case .ctrlAltDelete: return "Ctrl + Alt + Del"
        case .functionKey(let n): return "F\(n)"
        }
    }

    public var keyStrokes: [KeyStroke] {
        let down = CChar(KEY_ACTION_DOWN)
        let up = CChar(KEY_ACTION_UP)
        let alt = CChar(MODIFIER_ALT)
        let ctrl = CChar(MODIFIER_CTRL)
        let ext = CChar(MODIFIER_EXTENDED)

        switch self {
        case .escape:
            return [
                KeyStroke(vk: 0x1B, action: down, modifiers: 0),
                KeyStroke(vk: 0x1B, action: up, modifiers: 0)
            ]
        case .windows:
            return [
                KeyStroke(vk: 0x5B, action: down, modifiers: ext),
                KeyStroke(vk: 0x5B, action: up, modifiers: ext)
            ]
        case .altTab:
            return [
                KeyStroke(vk: 0xA4, action: down, modifiers: alt),
                KeyStroke(vk: 0x09, action: down, modifiers: alt),
                KeyStroke(vk: 0x09, action: up, modifiers: alt),
                KeyStroke(vk: 0xA4, action: up, modifiers: 0)
            ]
        case .ctrlAltDelete:
            let ctrlAlt = ctrl | alt
            return [
                KeyStroke(vk: 0xA2, action: down, modifiers: ctrl),
                KeyStroke(vk: 0xA4, action: down, modifiers: ctrlAlt),
                KeyStroke(vk: 0x2E, action: down, modifiers: ctrlAlt | ext),
                KeyStroke(vk: 0x2E, action: up, modifiers: ctrlAlt | ext),
                KeyStroke(vk: 0xA4, action: up, modifiers: ctrl),
                KeyStroke(vk: 0xA2, action: up, modifiers: 0)
            ]
        case .functionKey(let n):
            guard (1...12).contains(n) else { return [] }
            let vk = Int16(0x70 + (n - 1))
            return [
                KeyStroke(vk: vk, action: down, modifiers: 0),
                KeyStroke(vk: vk, action: up, modifiers: 0)
            ]
        }
    }

    public func send(using emitter: (Int16, CChar, CChar) -> Void = { LiSendKeyboardEvent($0, $1, $2) }) {
        for stroke in keyStrokes {
            emitter(stroke.vk, stroke.action, stroke.modifiers)
        }
    }
}
