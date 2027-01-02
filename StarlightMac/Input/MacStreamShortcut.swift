import AppKit

/// Moonlight's in-stream shortcuts. All of them are Ctrl+Option+Shift plus a letter.
enum MacStreamShortcut: String, CaseIterable, Identifiable, Sendable {
    case disconnect = "q"
    case disconnectAndQuit = "e"
    case toggleCapture = "z"
    case toggleFullScreen = "x"
    case toggleStats = "s"
    case toggleMouseMode = "m"
    case toggleCursor = "c"
    case togglePointerLock = "l"
    case toggleSystemKeys = "k"
    case typeClipboard = "v"
    case minimize = "d"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .disconnect: return "Disconnect"
        case .disconnectAndQuit: return "Disconnect and quit Starlight"
        case .toggleCapture: return "Capture or release mouse and keyboard"
        case .toggleFullScreen: return "Full screen"
        case .toggleStats: return "Performance stats"
        case .toggleMouseMode: return "Switch between game and desktop mouse"
        case .toggleCursor: return "Show or hide the Mac pointer (desktop mouse)"
        case .togglePointerLock: return "Keep the pointer inside the window (desktop mouse)"
        case .toggleSystemKeys: return "Send Command shortcuts to the PC or the Mac"
        case .typeClipboard: return "Type the clipboard on the PC"
        case .minimize: return "Minimize"
        }
    }

    var keysLabel: String { "⌃⌥⇧\(rawValue.uppercased())" }

    private static let keyCodes: [UInt16: MacStreamShortcut] = [
        0x0C: .disconnect, 0x0E: .disconnectAndQuit, 0x06: .toggleCapture, 0x07: .toggleFullScreen,
        0x01: .toggleStats, 0x2E: .toggleMouseMode, 0x08: .toggleCursor, 0x25: .togglePointerLock,
        0x28: .toggleSystemKeys, 0x09: .typeClipboard, 0x02: .minimize
    ]

    /// The typed letter wins so other keyboard layouts work, then the key's US position, as in Moonlight.
    static func match(keyCode: UInt16, characters: String?, modifierFlags: NSEvent.ModifierFlags) -> MacStreamShortcut? {
        guard MacKeyCodeMap.isReleaseChord(modifierFlags), !modifierFlags.contains(.command) else { return nil }
        if let characters, let typed = MacStreamShortcut(rawValue: characters.lowercased()) { return typed }
        return keyCodes[keyCode]
    }
}
