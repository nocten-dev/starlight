import StarlightCore

/// What the Mac shows and does when a host already has a stream running.
/// The host reports it through `currentgame` in serverinfo; a launch of a
/// different app while that is set fails on the host, so the library asks first.
enum MacRunningSessionPolicy {
    enum LaunchDecision: Equatable {
        case launch
        case resume
        case switchApps(runningTitle: String)
    }

    /// How often the library re-reads the host while no stream is open here,
    /// so a session started elsewhere (or left behind) shows up without a manual refresh.
    static let refreshInterval: Duration = .seconds(10)

    static func runningTitle(host: Host, apps: [StreamApp]) -> String? {
        guard host.currentGameId != 0 else { return nil }
        return apps.first(where: { $0.id == host.currentGameId })?.title
    }

    /// Sidebar status for an online, paired host.
    static func statusText(host: Host, apps: [StreamApp]) -> String {
        guard host.currentGameId != 0 else { return "Online" }
        if let title = runningTitle(host: host, apps: apps) {
            return "Streaming \(title)"
        }
        return "Busy"
    }

    static func decision(host: Host, app: StreamApp, apps: [StreamApp]) -> LaunchDecision {
        if host.currentGameId == 0 { return .launch }
        if host.currentGameId == app.id { return .resume }
        return .switchApps(runningTitle: runningTitle(host: host, apps: apps) ?? "the running app")
    }

    /// A launch that failed on the host while the host reports a running app
    /// means the old session is still holding it.
    static func isBlockedByRunningSession(error: StreamError?, host: Host?, wasResume: Bool) -> Bool {
        guard !wasResume, let host, host.currentGameId != 0, let error else { return false }
        switch error {
        case .serverError, .invalidResponse, .streamEnded:
            return true
        default:
            return false
        }
    }
}
