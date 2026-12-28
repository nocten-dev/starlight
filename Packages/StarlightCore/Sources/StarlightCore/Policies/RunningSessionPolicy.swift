import Foundation

/// Host-busy rules for the library: the host reports its running app in
/// serverinfo `currentgame` and rejects a new launch while one is held.
public enum RunningSessionPolicy {
    public enum LaunchDecision: Equatable, Sendable {
        case launch
        case resume
        case switchApps(runningTitle: String)
    }

    public static let refreshInterval: Duration = .seconds(10)

    public static func runningTitle(host: Host, apps: [StreamApp]) -> String? {
        guard host.currentGameId != 0 else { return nil }
        return apps.first(where: { $0.id == host.currentGameId })?.title
    }

    /// Moonshine's current game id may not be in the app list, so a match is
    /// only used to name the app, never to decide that a session is running.
    public static func statusText(host: Host, apps: [StreamApp]) -> String {
        guard host.currentGameId != 0 else { return "Online" }
        if let title = runningTitle(host: host, apps: apps) {
            return "Streaming \(title)"
        }
        return "Busy"
    }

    public static func decision(host: Host, app: StreamApp, apps: [StreamApp]) -> LaunchDecision {
        if host.currentGameId == 0 { return .launch }
        if host.currentGameId == app.id { return .resume }
        return .switchApps(runningTitle: runningTitle(host: host, apps: apps) ?? "another app")
    }

    /// Only the host's own rejection of /launch or /resume counts. A stream that
    /// started and then failed (no video, ports) is a different problem, even
    /// though the host then reports the app it just started.
    public static func isBlockedByRunningSession(error: StreamError?, host: Host?) -> Bool {
        guard let host, host.currentGameId != 0, case .serverError? = error else { return false }
        return true
    }
}
