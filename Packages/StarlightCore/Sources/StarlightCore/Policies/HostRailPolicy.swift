import Foundation

public enum HostListRailItem: String, Identifiable, Equatable, Sendable {
    case settings
    case refresh
    case addHost

    public var id: String { rawValue }
}

public enum HostDetailRailItem: String, Identifiable, Equatable, Sendable {
    case wakePC
    case pairHost
    case resumeApp
    case quitApp
    case toggleHiddenApps
    case refresh

    public var id: String { rawValue }
}

public enum HostRailPolicy {
    public static let maxButtons = 5

    public static func hostListTrailingItems(hostCount: Int, isRefreshing: Bool) -> [HostListRailItem] {
        var items: [HostListRailItem] = []
        if hostCount > 0 && !isRefreshing {
            items.append(.refresh)
        }
        items.append(.addHost)
        return Array(items.prefix(maxButtons))
    }

    public static func hostDetailItems(
        for host: Host,
        hiddenAppCount: Int,
        showingHiddenApps: Bool,
        isRefreshing: Bool
    ) -> [HostDetailRailItem] {
        var items: [HostDetailRailItem] = []

        if host.state == .offline && host.macAddress != nil {
            items.append(.wakePC)
        }

        if !host.isPaired {
            items.append(.pairHost)
        }

        if host.isPaired && host.state != .offline && host.currentGameId != 0 {
            items.append(.resumeApp)
            items.append(.quitApp)
        }

        if host.isPaired && (hiddenAppCount > 0 || showingHiddenApps) {
            items.append(.toggleHiddenApps)
        }

        if !isRefreshing {
            items.append(.refresh)
        }

        return Array(items.prefix(maxButtons))
    }
}
