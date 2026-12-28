import Foundation

public enum LibraryShortcut: CaseIterable, Sendable {
    case refreshHosts
    case addHost
    case settings
}

/// During a stream every key belongs to the host, so no menu shortcut may fire.
public struct KeyboardShortcutContext: Equatable, Sendable {
    public var streamActive = false
    public var addHostShowing = false
    public var settingsShowing = false
    public var pairingShowing = false

    public init(
        streamActive: Bool = false,
        addHostShowing: Bool = false,
        settingsShowing: Bool = false,
        pairingShowing: Bool = false
    ) {
        self.streamActive = streamActive
        self.addHostShowing = addHostShowing
        self.settingsShowing = settingsShowing
        self.pairingShowing = pairingShowing
    }

    public func isEnabled(_ shortcut: LibraryShortcut) -> Bool {
        guard !streamActive else { return false }
        switch shortcut {
        case .refreshHosts:
            return true
        case .addHost, .settings:
            return !addHostShowing && !settingsShowing && !pairingShowing
        }
    }
}
