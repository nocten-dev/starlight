import AppIntents
import Foundation

public struct HostEntity: AppEntity, Hashable {
    public static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "PC")
    public static let defaultQuery = HostEntityQuery()

    public let id: String
    public let name: String
    public let address: String
    public let isPaired: Bool

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            subtitle: "\(address)",
            image: .init(systemName: "desktopcomputer")
        )
    }

    public init(host: Host) {
        self.id = host.id.uuidString
        self.name = host.name
        self.address = host.displayAddress
        self.isPaired = host.isPaired
    }
}

public struct StreamAppEntity: AppEntity, Hashable {
    public static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Game or App")
    public static let defaultQuery = StreamAppEntityQuery()

    public let id: String
    public let hostID: UUID
    public let hostName: String
    public let appID: Int
    public let title: String

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: "\(hostName)",
            image: .init(systemName: "gamecontroller"),
            synonyms: ["\(title) on \(hostName)"]
        )
    }

    public init(host: Host, app: StreamApp) {
        self.id = Self.makeID(hostID: host.id, appID: app.id)
        self.hostID = host.id
        self.hostName = host.name
        self.appID = app.id
        self.title = app.title
    }

    public static func makeID(hostID: UUID, appID: Int) -> String {
        "\(hostID.uuidString):\(appID)"
    }
}

public enum StarlightIntentCatalog {
    public static func hostEntities(for identifiers: [String], hosts: [Host]) -> [HostEntity] {
        var matched: [HostEntity] = []
        var seen = Set<String>()
        for identifier in identifiers {
            if let host = StarlightRouteResolver.findHost(matching: identifier, in: hosts),
               seen.insert(host.id.uuidString).inserted {
                matched.append(HostEntity(host: host))
            }
        }
        return matched
    }

    public static func hostEntities(matching query: String, hosts: [Host]) -> [HostEntity] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let sorted = sortedHosts(hosts)
        guard !trimmed.isEmpty else {
            return sorted.map(HostEntity.init(host:))
        }
        return sorted
            .filter {
                $0.name.localizedCaseInsensitiveContains(trimmed)
                    || $0.address.localizedCaseInsensitiveContains(trimmed)
            }
            .map(HostEntity.init(host:))
    }

    public static func suggestedHostEntities(hosts: [Host]) -> [HostEntity] {
        sortedHosts(hosts).map(HostEntity.init(host:))
    }

    public static func appEntities(
        for identifiers: [String],
        hosts: [Host],
        appsByHostID: [UUID: [StreamApp]]
    ) -> [StreamAppEntity] {
        let hostsByID = Dictionary(uniqueKeysWithValues: hosts.map { ($0.id, $0) })
        var matched: [StreamAppEntity] = []
        var seen = Set<String>()

        for identifier in identifiers {
            let parts = identifier.split(separator: ":", maxSplits: 1)
            if parts.count == 2,
               let hostID = UUID(uuidString: String(parts[0])),
               let appID = Int(parts[1]),
               let host = hostsByID[hostID],
               let app = (appsByHostID[hostID] ?? []).first(where: { $0.id == appID }) {
                let entity = StreamAppEntity(host: host, app: app)
                if seen.insert(entity.id).inserted {
                    matched.append(entity)
                }
            } else if let appID = Int(identifier) {
                for host in sortedHosts(hosts) {
                    if let app = (appsByHostID[host.id] ?? []).first(where: { $0.id == appID }) {
                        let entity = StreamAppEntity(host: host, app: app)
                        if seen.insert(entity.id).inserted {
                            matched.append(entity)
                        }
                        break
                    }
                }
            }
        }
        return matched
    }

    public static func appEntities(
        matching query: String,
        hosts: [Host],
        appsByHostID: [UUID: [StreamApp]],
        hiddenByHostID: [UUID: Set<Int>] = [:]
    ) -> [StreamAppEntity] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = suggestedAppEntities(hosts: hosts, appsByHostID: appsByHostID, hiddenByHostID: hiddenByHostID)
        guard !trimmed.isEmpty else { return all }
        return all.filter { entity in
            let combined = "\(entity.title) on \(entity.hostName)"
            return entity.title.localizedCaseInsensitiveContains(trimmed)
                || entity.hostName.localizedCaseInsensitiveContains(trimmed)
                || combined.localizedCaseInsensitiveContains(trimmed)
        }
    }

    public static func suggestedAppEntities(
        hosts: [Host],
        appsByHostID: [UUID: [StreamApp]],
        hiddenByHostID: [UUID: Set<Int>] = [:]
    ) -> [StreamAppEntity] {
        var result: [StreamAppEntity] = []
        for host in sortedHosts(hosts) where host.isPaired {
            let hidden = hiddenByHostID[host.id] ?? []
            let apps = (appsByHostID[host.id] ?? [])
                .filter { !hidden.contains($0.id) }
                .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            for app in apps {
                result.append(StreamAppEntity(host: host, app: app))
            }
        }
        return result
    }

    private static func sortedHosts(_ hosts: [Host]) -> [Host] {
        hosts.sorted { lhs, rhs in
            if lhs.isPaired != rhs.isPaired {
                return lhs.isPaired && !rhs.isPaired
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
}

public struct HostEntityQuery: EntityStringQuery {
    @Dependency
    private var model: AppModel

    public init() {}

    @MainActor
    public func entities(for identifiers: [HostEntity.ID]) async throws -> [HostEntity] {
        StarlightIntentCatalog.hostEntities(for: identifiers, hosts: model.hosts)
    }

    @MainActor
    public func entities(matching string: String) async throws -> [HostEntity] {
        StarlightIntentCatalog.hostEntities(matching: string, hosts: model.hosts)
    }

    @MainActor
    public func suggestedEntities() async throws -> [HostEntity] {
        StarlightIntentCatalog.suggestedHostEntities(hosts: model.hosts)
    }
}

public struct StreamAppEntityQuery: EntityStringQuery {
    @Dependency
    private var model: AppModel

    public init() {}

    @MainActor
    public func entities(for identifiers: [StreamAppEntity.ID]) async throws -> [StreamAppEntity] {
        await model.ensureCachedAppsLoadedForIntents()
        return StarlightIntentCatalog.appEntities(
            for: identifiers,
            hosts: model.hosts,
            appsByHostID: model.appsByHostID
        )
    }

    @MainActor
    public func entities(matching string: String) async throws -> [StreamAppEntity] {
        await model.ensureCachedAppsLoadedForIntents()
        return StarlightIntentCatalog.appEntities(
            matching: string,
            hosts: model.hosts,
            appsByHostID: model.appsByHostID,
            hiddenByHostID: model.hiddenAppIDsByHostID
        )
    }

    @MainActor
    public func suggestedEntities() async throws -> [StreamAppEntity] {
        await model.ensureCachedAppsLoadedForIntents()
        return StarlightIntentCatalog.suggestedAppEntities(
            hosts: model.hosts,
            appsByHostID: model.appsByHostID,
            hiddenByHostID: model.hiddenAppIDsByHostID
        )
    }
}

public struct StartStreamIntent: AppIntent {
    public static let title: LocalizedStringResource = "Start Stream"
    public static let description = IntentDescription("Opens Starlight and starts streaming a game or app from a PC.")
    public static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter(title: "App")
    public var app: StreamAppEntity

    @Parameter(title: "PC")
    public var host: HostEntity?

    @Dependency
    private var model: AppModel

    public init() {}

    public static var parameterSummary: some ParameterSummary {
        Summary("Stream \(\.$app) on \(\.$host)")
    }

    @MainActor
    public func perform() async throws -> some IntentResult {
        let hostQuery = host?.id ?? app.hostID.uuidString
        _ = await model.handleRoute(.startStream(hostQuery: hostQuery, appQuery: String(app.appID)))
        return .result()
    }
}

public struct OpenHostIntent: OpenIntent {
    public static let title: LocalizedStringResource = "Open PC"
    public static let description = IntentDescription("Opens a PC in Starlight.")
    public static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter(title: "PC")
    public var target: HostEntity

    @Dependency
    private var model: AppModel

    public init() {}

    public static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$target)")
    }

    @MainActor
    public func perform() async throws -> some IntentResult {
        _ = await model.handleRoute(.openHost(hostQuery: target.id))
        return .result()
    }
}

public struct StarlightShortcuts: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartStreamIntent(),
            phrases: [
                "Stream \(\.$app) with \(.applicationName)",
                "Start \(\.$app) in \(.applicationName)",
                "Stream with \(.applicationName)"
            ],
            shortTitle: "Start Stream",
            systemImageName: "play.tv"
        )
        AppShortcut(
            intent: OpenHostIntent(),
            phrases: [
                "Open \(\.$target) in \(.applicationName)",
                "Show \(\.$target) in \(.applicationName)"
            ],
            shortTitle: "Open PC",
            systemImageName: "desktopcomputer"
        )
    }
}
