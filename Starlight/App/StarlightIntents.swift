import AppIntents
import Foundation

struct HostEntity: AppEntity, Hashable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "PC")
    static let defaultQuery = HostEntityQuery()

    let id: String
    let name: String
    let address: String
    let isPaired: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            subtitle: "\(address)",
            image: .init(systemName: "desktopcomputer")
        )
    }

    init(host: Host) {
        self.id = host.id.uuidString
        self.name = host.name
        self.address = host.displayAddress
        self.isPaired = host.isPaired
    }
}

struct StreamAppEntity: AppEntity, Hashable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Game or App")
    static let defaultQuery = StreamAppEntityQuery()

    let id: String
    let hostID: UUID
    let hostName: String
    let appID: Int
    let title: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: "\(hostName)",
            image: .init(systemName: "gamecontroller"),
            synonyms: ["\(title) on \(hostName)"]
        )
    }

    init(host: Host, app: StreamApp) {
        self.id = Self.makeID(hostID: host.id, appID: app.id)
        self.hostID = host.id
        self.hostName = host.name
        self.appID = app.id
        self.title = app.title
    }

    static func makeID(hostID: UUID, appID: Int) -> String {
        "\(hostID.uuidString):\(appID)"
    }
}

enum StarlightIntentCatalog {
    static func hostEntities(for identifiers: [String], hosts: [Host]) -> [HostEntity] {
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

    static func hostEntities(matching query: String, hosts: [Host]) -> [HostEntity] {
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

    static func suggestedHostEntities(hosts: [Host]) -> [HostEntity] {
        sortedHosts(hosts).map(HostEntity.init(host:))
    }

    static func appEntities(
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

    static func appEntities(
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

    static func suggestedAppEntities(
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

struct HostEntityQuery: EntityStringQuery {
    @Dependency
    private var model: AppModel

    @MainActor
    func entities(for identifiers: [HostEntity.ID]) async throws -> [HostEntity] {
        StarlightIntentCatalog.hostEntities(for: identifiers, hosts: model.hosts)
    }

    @MainActor
    func entities(matching string: String) async throws -> [HostEntity] {
        StarlightIntentCatalog.hostEntities(matching: string, hosts: model.hosts)
    }

    @MainActor
    func suggestedEntities() async throws -> [HostEntity] {
        StarlightIntentCatalog.suggestedHostEntities(hosts: model.hosts)
    }
}

struct StreamAppEntityQuery: EntityStringQuery {
    @Dependency
    private var model: AppModel

    @MainActor
    func entities(for identifiers: [StreamAppEntity.ID]) async throws -> [StreamAppEntity] {
        await model.ensureCachedAppsLoadedForIntents()
        return StarlightIntentCatalog.appEntities(
            for: identifiers,
            hosts: model.hosts,
            appsByHostID: model.appsByHostID
        )
    }

    @MainActor
    func entities(matching string: String) async throws -> [StreamAppEntity] {
        await model.ensureCachedAppsLoadedForIntents()
        return StarlightIntentCatalog.appEntities(
            matching: string,
            hosts: model.hosts,
            appsByHostID: model.appsByHostID,
            hiddenByHostID: model.hiddenAppIDsByHostID
        )
    }

    @MainActor
    func suggestedEntities() async throws -> [StreamAppEntity] {
        await model.ensureCachedAppsLoadedForIntents()
        return StarlightIntentCatalog.suggestedAppEntities(
            hosts: model.hosts,
            appsByHostID: model.appsByHostID,
            hiddenByHostID: model.hiddenAppIDsByHostID
        )
    }
}

struct StartStreamIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Stream"
    static let description = IntentDescription("Opens Starlight and starts streaming a game or app from a PC.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter(title: "App")
    var app: StreamAppEntity

    @Parameter(title: "PC")
    var host: HostEntity?

    @Dependency
    private var model: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Stream \(\.$app) on \(\.$host)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let hostQuery = host?.id ?? app.hostID.uuidString
        _ = await model.handleRoute(.startStream(hostQuery: hostQuery, appQuery: String(app.appID)))
        return .result()
    }
}

struct OpenHostIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open PC"
    static let description = IntentDescription("Opens a PC in Starlight.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter(title: "PC")
    var target: HostEntity

    @Dependency
    private var model: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$target)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        _ = await model.handleRoute(.openHost(hostQuery: target.id))
        return .result()
    }
}

struct StarlightShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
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
