import Foundation

enum LibraryShortcut: CaseIterable, Sendable {
    case refreshHosts
    case addHost
    case settings
}

/// During a stream every key belongs to the host, so no menu shortcut may fire.
struct KeyboardShortcutContext: Equatable, Sendable {
    var streamActive = false
    var addHostShowing = false
    var settingsShowing = false
    var pairingShowing = false

    func isEnabled(_ shortcut: LibraryShortcut) -> Bool {
        guard !streamActive else { return false }
        switch shortcut {
        case .refreshHosts:
            return true
        case .addHost, .settings:
            return !addHostShowing && !settingsShowing && !pairingShowing
        }
    }
}
