import Foundation

public enum StarlightRoute: Equatable, Sendable {
    case openHost(hostQuery: String)
    case startStream(hostQuery: String, appQuery: String)
}

public enum StarlightURLError: Error, Equatable, Sendable {
    case invalidScheme
    case unknownAction(String)
    case missingHost
    case missingApp

    public var userMessage: String {
        switch self {
        case .invalidScheme:
            return "That link is not a Starlight link."
        case .unknownAction(let action):
            return action.isEmpty
                ? "That Starlight link is missing an action."
                : "Starlight does not recognize the link action \"\(action)\"."
        case .missingHost:
            return "That Starlight link is missing a host."
        case .missingApp:
            return "That Starlight link is missing an app."
        }
    }
}

public enum StarlightRouteOutcome: Equatable, Sendable {
    case openedHost(UUID)
    case startedStream(hostID: UUID, appID: Int)
    case promptedLaunch(hostID: UUID, appID: Int)
    case promptedSwitch(hostID: UUID, runningTitle: String, targetAppID: Int)
    case promptedReplaceStream(currentHostName: String, currentAppTitle: String, targetHostID: UUID, targetAppID: Int)
    case notPaired(hostName: String)
    case hostOffline(hostName: String)
    case unknownHost(String)
    case unknownApp(hostName: String, appQuery: String)
}

public enum StarlightURLParser {
    public static let scheme = "starlight"

    public static func parse(_ url: URL) -> Result<StarlightRoute, StarlightURLError> {
        guard url.scheme?.lowercased() == scheme else {
            return .failure(.invalidScheme)
        }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return .failure(.unknownAction(""))
        }

        let rawAction: String
        if let host = components.host, !host.isEmpty {
            rawAction = host.lowercased()
        } else {
            let trimmedPath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            rawAction = trimmedPath.split(separator: "/").first.map { String($0).lowercased() } ?? ""
        }

        let items = components.queryItems ?? []
        func queryValue(_ name: String) -> String? {
            for item in items where item.name.caseInsensitiveCompare(name) == .orderedSame {
                let trimmed = item.value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
            return nil
        }

        switch rawAction {
        case "host":
            guard let hostQuery = queryValue("host") else {
                return .failure(.missingHost)
            }
            return .success(.openHost(hostQuery: hostQuery))

        case "stream":
            guard let hostQuery = queryValue("host") else {
                return .failure(.missingHost)
            }
            guard let appQuery = queryValue("app") else {
                return .failure(.missingApp)
            }
            return .success(.startStream(hostQuery: hostQuery, appQuery: appQuery))

        default:
            return .failure(.unknownAction(rawAction))
        }
    }

    public static func hostURL(host: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "host"
        components.queryItems = [URLQueryItem(name: "host", value: host)]
        return components.url
    }

    public static func streamURL(host: String, app: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "stream"
        components.queryItems = [
            URLQueryItem(name: "host", value: host),
            URLQueryItem(name: "app", value: app)
        ]
        return components.url
    }
}

public enum StarlightRouteResolver {
    public static func findHost(matching query: String, in hosts: [Host]) -> Host? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let uuid = UUID(uuidString: trimmed),
           let byUUID = hosts.first(where: { $0.id == uuid }) {
            return byUUID
        }
        if let byUniqueID = hosts.first(where: {
            guard let uniqueId = $0.uniqueId, !uniqueId.isEmpty else { return false }
            return uniqueId.caseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            return byUniqueID
        }
        if let byName = hosts.first(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return byName
        }
        if let byAddress = hosts.first(where: {
            $0.address.caseInsensitiveCompare(trimmed) == .orderedSame
                || $0.displayAddress.caseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            return byAddress
        }
        return nil
    }

    public static func findApp(matching query: String, in apps: [StreamApp]) -> StreamApp? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let numericID = Int(trimmed),
           let byID = apps.first(where: { $0.id == numericID }) {
            return byID
        }
        if let byTitle = apps.first(where: { $0.title.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return byTitle
        }
        return nil
    }
}
