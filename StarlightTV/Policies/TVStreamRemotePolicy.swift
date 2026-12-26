import StarlightCore

enum TVStreamRemoteAction: Equatable, Sendable {
    case openMenu
    case closeMenu
    case dismissStream
}

enum TVStreamMenuItem: String, CaseIterable, Identifiable, Sendable {
    case resume
    case toggleStats
    case disconnect
    case quitApp

    var id: String { rawValue }
}

enum TVStreamRemotePolicy {
    static let forwardsRemoteClicksToHost = false

    static func actionForMenuPress(
        isMenuPresented: Bool,
        state: StreamLifecycleState
    ) -> TVStreamRemoteAction {
        if case .ended = state {
            return .dismissStream
        }
        return isMenuPresented ? .closeMenu : .openMenu
    }

    static func shouldAllowControllerUserInteraction(
        isMenuPresented: Bool,
        state: StreamLifecycleState,
        connectedControllerCount: Int
    ) -> Bool {
        if isMenuPresented || connectedControllerCount == 0 {
            return true
        }
        switch state {
        case .streaming, .connecting, .reconnecting:
            return false
        case .idle, .pausedForResume, .ended:
            return true
        }
    }
}
