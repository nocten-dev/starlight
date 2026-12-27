import Foundation

protocol CloudKeyValueBacking: AnyObject, Sendable {
    func data(forKey key: String) -> Data?
    func set(_ data: Data?, forKey key: String)
    func removeObject(forKey key: String)
    @discardableResult func synchronize() -> Bool
}

final class UbiquitousKeyValueBacking: CloudKeyValueBacking, @unchecked Sendable {
    private let store: NSUbiquitousKeyValueStore

    init(store: NSUbiquitousKeyValueStore = .default) {
        self.store = store
    }

    func data(forKey key: String) -> Data? {
        store.data(forKey: key)
    }

    func set(_ data: Data?, forKey key: String) {
        if let data {
            store.set(data, forKey: key)
        } else {
            store.removeObject(forKey: key)
        }
    }

    func removeObject(forKey key: String) {
        store.removeObject(forKey: key)
    }

    @discardableResult
    func synchronize() -> Bool {
        store.synchronize()
    }
}

struct SyncedHostPayload: Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var hasCustomName: Bool
    var address: String
    var httpPort: Int
    var httpsPort: Int
    var uniqueId: String?
    var macAddress: String?
    var serverCertPEM: String?
    var appVersion: String?
    var gfeVersion: String?
    var serverCodecModeSupport: Int
    var isPaired: Bool
    var pairedWithClientUniqueId: String?
    var pairedWithClientCert: String?
    var alternateAddresses: [HostAddress]
    var externalAddress: HostAddress?
    var lastStunLookupAt: Date?

    init(host: Host, localClientUniqueId: String?, localClientCert: String? = nil) {
        self.id = host.id
        self.name = host.name
        self.hasCustomName = host.hasCustomName
        self.address = host.address
        self.httpPort = host.httpPort
        self.httpsPort = host.httpsPort
        self.uniqueId = host.uniqueId
        self.macAddress = host.macAddress
        self.serverCertPEM = host.serverCertPEM
        self.appVersion = host.appVersion
        self.gfeVersion = host.gfeVersion
        self.serverCodecModeSupport = host.serverCodecModeSupport
        self.isPaired = host.isPaired
        self.pairedWithClientUniqueId = host.pairedWithClientUniqueId ?? (host.isPaired ? localClientUniqueId : nil)
        self.pairedWithClientCert = host.pairedWithClientCert ?? (host.isPaired ? localClientCert : nil)
        self.alternateAddresses = host.alternateAddresses
        self.externalAddress = host.externalAddress
        self.lastStunLookupAt = host.lastStunLookupAt
    }

    func toHost(existingLocal: Host?, localClientUniqueId: String?, localClientCert: String? = nil) -> Host {
        let resolvedPaired = Self.resolvePaired(
            syncedPaired: isPaired,
            pairedWithClientUniqueId: pairedWithClientUniqueId,
            localClientUniqueId: localClientUniqueId,
            pairedWithClientCert: pairedWithClientCert,
            localClientCert: localClientCert
        )
        return Host(
            id: id,
            name: name,
            hasCustomName: hasCustomName,
            address: address,
            httpPort: httpPort,
            httpsPort: httpsPort,
            uniqueId: uniqueId,
            macAddress: macAddress,
            serverCertPEM: serverCertPEM,
            appVersion: appVersion,
            gfeVersion: gfeVersion,
            serverCodecModeSupport: serverCodecModeSupport,
            isPaired: resolvedPaired,
            pairedWithClientUniqueId: pairedWithClientUniqueId,
            pairedWithClientCert: pairedWithClientCert,
            currentGameId: existingLocal?.currentGameId ?? 0,
            state: existingLocal?.state ?? .unknown,
            alternateAddresses: alternateAddresses,
            externalAddress: externalAddress,
            lastStunLookupAt: lastStunLookupAt
        )
    }

    static func resolvePaired(
        syncedPaired: Bool,
        pairedWithClientUniqueId: String?,
        localClientUniqueId: String?,
        pairedWithClientCert: String? = nil,
        localClientCert: String? = nil
    ) -> Bool {
        guard syncedPaired else { return false }
        // hosts trust the client cert, which syncs with icloud keychain; the unique id can differ per device
        if let pairedCert = pairedWithClientCert, !pairedCert.isEmpty, let localCert = localClientCert, !localCert.isEmpty {
            return pairedCert == localCert
        }
        guard let pairedUID = pairedWithClientUniqueId, !pairedUID.isEmpty,
              let localUID = localClientUniqueId, !localUID.isEmpty else {
            return false
        }
        return pairedUID.caseInsensitiveCompare(localUID) == .orderedSame
    }
}

struct SyncedHostRecord: Codable, Equatable, Sendable {
    var host: SyncedHostPayload
    var updatedAt: Date
}

struct SyncedSettingsPayload: Codable, Equatable, Sendable {
    var codec: VideoCodecPreference
    var enableHDR: Bool
    var fullColorRange: Bool
    var framePacing: FramePacingMode
    var audioChannels: AudioChannelConfiguration
    var playAudioOnPC: Bool
    var touchMode: TouchInputMode
    var onScreenControls: OnScreenControlsLevel
    var railMode: StreamRailMode
    var multiController: Bool
    var swapABXYButtons: Bool
    var controllerBrowsing: Bool
    var networkMode: StreamNetworkMode
    var optimizeGameSettings: Bool
    var showStatsOverlay: Bool
    var enablePictureInPicture: Bool
    var backgroundGracePeriod: BackgroundGracePeriod

    init(from settings: StreamSettings) {
        self.codec = settings.codec
        self.enableHDR = settings.enableHDR
        self.fullColorRange = settings.fullColorRange
        self.framePacing = settings.framePacing
        self.audioChannels = settings.audioChannels
        self.playAudioOnPC = settings.playAudioOnPC
        self.touchMode = settings.touchMode
        self.onScreenControls = settings.onScreenControls
        self.railMode = settings.railMode
        self.multiController = settings.multiController
        self.swapABXYButtons = settings.swapABXYButtons
        self.controllerBrowsing = settings.controllerBrowsing
        self.networkMode = settings.networkMode
        self.optimizeGameSettings = settings.optimizeGameSettings
        self.showStatsOverlay = settings.showStatsOverlay
        self.enablePictureInPicture = settings.enablePictureInPicture
        self.backgroundGracePeriod = settings.backgroundGracePeriod
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        codec = try c.decode(VideoCodecPreference.self, forKey: .codec)
        enableHDR = try c.decode(Bool.self, forKey: .enableHDR)
        fullColorRange = try c.decode(Bool.self, forKey: .fullColorRange)
        framePacing = try c.decode(FramePacingMode.self, forKey: .framePacing)
        audioChannels = try c.decode(AudioChannelConfiguration.self, forKey: .audioChannels)
        playAudioOnPC = try c.decode(Bool.self, forKey: .playAudioOnPC)
        touchMode = try c.decode(TouchInputMode.self, forKey: .touchMode)
        onScreenControls = try c.decode(OnScreenControlsLevel.self, forKey: .onScreenControls)
        railMode = try c.decode(StreamRailMode.self, forKey: .railMode)
        multiController = try c.decode(Bool.self, forKey: .multiController)
        swapABXYButtons = try c.decode(Bool.self, forKey: .swapABXYButtons)
        controllerBrowsing = try c.decodeIfPresent(Bool.self, forKey: .controllerBrowsing) ?? true
        networkMode = try c.decode(StreamNetworkMode.self, forKey: .networkMode)
        optimizeGameSettings = try c.decode(Bool.self, forKey: .optimizeGameSettings)
        showStatsOverlay = try c.decode(Bool.self, forKey: .showStatsOverlay)
        enablePictureInPicture = try c.decodeIfPresent(Bool.self, forKey: .enablePictureInPicture) ?? true
        backgroundGracePeriod = try c.decodeIfPresent(BackgroundGracePeriod.self, forKey: .backgroundGracePeriod) ?? .seconds60
    }

    func applying(to local: StreamSettings) -> StreamSettings {
        var copy = local
        copy.codec = codec
        copy.enableHDR = enableHDR
        copy.fullColorRange = fullColorRange
        copy.framePacing = framePacing
        copy.audioChannels = audioChannels
        copy.playAudioOnPC = playAudioOnPC
        copy.touchMode = touchMode
        copy.onScreenControls = onScreenControls
        copy.railMode = railMode
        copy.multiController = multiController
        copy.swapABXYButtons = swapABXYButtons
        copy.controllerBrowsing = controllerBrowsing
        copy.networkMode = networkMode
        copy.optimizeGameSettings = optimizeGameSettings
        copy.showStatsOverlay = showStatsOverlay
        copy.enablePictureInPicture = enablePictureInPicture
        copy.backgroundGracePeriod = backgroundGracePeriod
        return copy
    }
}

struct SyncedSettingsRecord: Codable, Equatable, Sendable {
    var settings: SyncedSettingsPayload
    var updatedAt: Date
}

struct LocalCloudSyncState: Codable, Equatable, Sendable {
    var hostUpdatedAt: [UUID: Date]
    var tombstones: [UUID: Date]
    var settingsUpdatedAt: Date?
    var lastSyncedSettings: SyncedSettingsPayload?
    var lastSyncedHosts: [UUID: SyncedHostPayload]

    init(
        hostUpdatedAt: [UUID: Date] = [:],
        tombstones: [UUID: Date] = [:],
        settingsUpdatedAt: Date? = nil,
        lastSyncedSettings: SyncedSettingsPayload? = nil,
        lastSyncedHosts: [UUID: SyncedHostPayload] = [:]
    ) {
        self.hostUpdatedAt = hostUpdatedAt
        self.tombstones = tombstones
        self.settingsUpdatedAt = settingsUpdatedAt
        self.lastSyncedSettings = lastSyncedSettings
        self.lastSyncedHosts = lastSyncedHosts
    }
}

struct CloudHostMergeResult: Equatable, Sendable {
    var hosts: [Host]
    var records: [UUID: SyncedHostRecord]
    var tombstones: [UUID: Date]
    var shouldPushRemote: Bool
}

struct CloudSettingsMergeResult: Equatable, Sendable {
    var settings: StreamSettings
    var updatedAt: Date
    var shouldPushRemote: Bool
}

enum CloudSyncMerger {
    static let defaultTombstoneTTL: TimeInterval = 90 * 86_400

    static func pruneTombstones(
        _ tombstones: [UUID: Date],
        now: Date,
        ttl: TimeInterval = defaultTombstoneTTL
    ) -> [UUID: Date] {
        tombstones.filter { now.timeIntervalSince($0.value) <= ttl }
    }

    static func mergeHosts(
        localHosts: [Host],
        localUpdatedAt: [UUID: Date],
        localTombstones: [UUID: Date],
        remoteRecords: [UUID: SyncedHostRecord],
        remoteTombstones: [UUID: Date],
        localClientUniqueId: String?,
        localClientCert: String? = nil,
        now: Date,
        tombstoneTTL: TimeInterval = defaultTombstoneTTL
    ) -> CloudHostMergeResult {
        var combinedTombstones = localTombstones
        for (id, remoteDeletedAt) in remoteTombstones {
            if let existing = combinedTombstones[id] {
                combinedTombstones[id] = max(existing, remoteDeletedAt)
            } else {
                combinedTombstones[id] = remoteDeletedAt
            }
        }
        var activeTombstones = pruneTombstones(combinedTombstones, now: now, ttl: tombstoneTTL)

        var localHostByID: [UUID: Host] = [:]
        var localRecords: [UUID: SyncedHostRecord] = [:]
        for host in localHosts {
            localHostByID[host.id] = host
            let payload = SyncedHostPayload(host: host, localClientUniqueId: localClientUniqueId, localClientCert: localClientCert)
            let timestamp = localUpdatedAt[host.id] ?? (remoteRecords[host.id] == nil ? now : Date.distantPast)
            localRecords[host.id] = SyncedHostRecord(host: payload, updatedAt: timestamp)
        }

        let allIDs = Set(localRecords.keys).union(remoteRecords.keys)
        var winningRecords: [UUID: SyncedHostRecord] = [:]

        for id in allIDs {
            let winner: SyncedHostRecord
            switch (localRecords[id], remoteRecords[id]) {
            case (let local?, let remote?):
                if remote.updatedAt > local.updatedAt {
                    winner = remote
                } else if local.updatedAt > remote.updatedAt {
                    winner = local
                } else if remote.host.isPaired != local.host.isPaired {
                    winner = remote.host.isPaired ? remote : local
                } else {
                    winner = remote
                }
            case (let local?, nil):
                winner = local
            case (nil, let remote?):
                winner = remote
            case (nil, nil):
                continue
            }

            if let deletedAt = activeTombstones[id], deletedAt >= winner.updatedAt {
                continue
            }
            activeTombstones.removeValue(forKey: id)
            winningRecords[id] = winner
        }

        var orderedHosts: [Host] = []
        var seen = Set<UUID>()
        for host in localHosts {
            if let record = winningRecords[host.id] {
                orderedHosts.append(record.host.toHost(existingLocal: host, localClientUniqueId: localClientUniqueId, localClientCert: localClientCert))
                seen.insert(host.id)
            }
        }
        let addedRemote = winningRecords.values
            .filter { !seen.contains($0.host.id) }
            .sorted {
                if $0.host.name.caseInsensitiveCompare($1.host.name) != .orderedSame {
                    return $0.host.name.caseInsensitiveCompare($1.host.name) == .orderedAscending
                }
                return $0.host.id.uuidString < $1.host.id.uuidString
            }
        for record in addedRemote {
            orderedHosts.append(record.host.toHost(existingLocal: nil, localClientUniqueId: localClientUniqueId, localClientCert: localClientCert))
        }

        let shouldPush = winningRecords != remoteRecords || activeTombstones != remoteTombstones
        return CloudHostMergeResult(
            hosts: orderedHosts,
            records: winningRecords,
            tombstones: activeTombstones,
            shouldPushRemote: shouldPush
        )
    }

    static func mergeSettings(
        localSettings: StreamSettings,
        localUpdatedAt: Date?,
        remoteRecord: SyncedSettingsRecord?,
        now: Date
    ) -> CloudSettingsMergeResult {
        guard let remoteRecord else {
            return CloudSettingsMergeResult(
                settings: localSettings,
                updatedAt: localUpdatedAt ?? now,
                shouldPushRemote: true
            )
        }

        let localTimestamp = localUpdatedAt ?? Date.distantPast
        if remoteRecord.updatedAt > localTimestamp {
            return CloudSettingsMergeResult(
                settings: remoteRecord.settings.applying(to: localSettings),
                updatedAt: remoteRecord.updatedAt,
                shouldPushRemote: false
            )
        }

        if localTimestamp > remoteRecord.updatedAt {
            let localPayload = SyncedSettingsPayload(from: localSettings)
            return CloudSettingsMergeResult(
                settings: localSettings,
                updatedAt: localTimestamp,
                shouldPushRemote: localPayload != remoteRecord.settings
            )
        }

        return CloudSettingsMergeResult(
            settings: localSettings,
            updatedAt: remoteRecord.updatedAt,
            shouldPushRemote: false
        )
    }
}

final class CloudSyncStore: @unchecked Sendable {
    static let hostsKey = "starlight.sync.hosts.v1"
    static let tombstonesKey = "starlight.sync.tombstones.v1"
    static let settingsKey = "starlight.sync.settings.v1"

    private let backing: any CloudKeyValueBacking
    private let settingsStore: SettingsStore
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(
        backing: any CloudKeyValueBacking = UbiquitousKeyValueBacking(),
        settingsStore: SettingsStore = SettingsStore()
    ) {
        self.backing = backing
        self.settingsStore = settingsStore
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
    }

    func recordLocalHostsChanged(
        hosts: [Host],
        removedHostIDs: [UUID] = [],
        localClientUniqueId: String?,
        localClientCert: String? = nil,
        syncEnabled: Bool,
        now: Date = Date()
    ) {
        var state = settingsStore.loadLocalSyncState()
        var changedAny = false

        for removedID in removedHostIDs {
            state.tombstones[removedID] = now
            state.hostUpdatedAt.removeValue(forKey: removedID)
            state.lastSyncedHosts.removeValue(forKey: removedID)
            changedAny = true
        }

        for host in hosts {
            let payload = SyncedHostPayload(host: host, localClientUniqueId: localClientUniqueId, localClientCert: localClientCert)
            if state.lastSyncedHosts[host.id] != payload {
                state.lastSyncedHosts[host.id] = payload
                state.hostUpdatedAt[host.id] = now
                state.tombstones.removeValue(forKey: host.id)
                changedAny = true
            }
        }

        state.tombstones = CloudSyncMerger.pruneTombstones(state.tombstones, now: now)
        settingsStore.saveLocalSyncState(state)

        guard syncEnabled, changedAny else { return }
        let remoteRecords = readRemoteHosts()
        let remoteTombstones = readRemoteTombstones()
        let merged = CloudSyncMerger.mergeHosts(
            localHosts: hosts,
            localUpdatedAt: state.hostUpdatedAt,
            localTombstones: state.tombstones,
            remoteRecords: remoteRecords,
            remoteTombstones: remoteTombstones,
            localClientUniqueId: localClientUniqueId,
            localClientCert: localClientCert,
            now: now
        )
        if merged.shouldPushRemote {
            writeRemoteHosts(merged.records)
            writeRemoteTombstones(merged.tombstones)
            _ = backing.synchronize()
        }
    }

    func recordLocalSettingsChanged(
        _ settings: StreamSettings,
        syncEnabled: Bool,
        now: Date = Date()
    ) {
        var state = settingsStore.loadLocalSyncState()
        let payload = SyncedSettingsPayload(from: settings)
        guard state.lastSyncedSettings != payload else { return }

        state.lastSyncedSettings = payload
        state.settingsUpdatedAt = now
        settingsStore.saveLocalSyncState(state)

        guard syncEnabled else { return }
        writeRemoteSettings(SyncedSettingsRecord(settings: payload, updatedAt: now))
        _ = backing.synchronize()
    }

    func syncNow(
        localHosts: [Host],
        localSettings: StreamSettings,
        localClientUniqueId: String?,
        localClientCert: String? = nil,
        now: Date = Date()
    ) -> (hosts: [Host], settings: StreamSettings)? {
        guard localSettings.iCloudSyncEnabled else { return nil }

        _ = backing.synchronize()
        var state = settingsStore.loadLocalSyncState()

        // Catch any local edits made while sync was disabled before merging with remote.
        for host in localHosts {
            let payload = SyncedHostPayload(host: host, localClientUniqueId: localClientUniqueId, localClientCert: localClientCert)
            if state.lastSyncedHosts[host.id] != payload && state.hostUpdatedAt[host.id] == nil {
                state.lastSyncedHosts[host.id] = payload
            }
        }
        let localSettingsPayload = SyncedSettingsPayload(from: localSettings)
        if state.lastSyncedSettings != localSettingsPayload && state.settingsUpdatedAt == nil {
            state.lastSyncedSettings = localSettingsPayload
        }

        let remoteHosts = readRemoteHosts()
        let remoteTombstones = readRemoteTombstones()
        let hostResult = CloudSyncMerger.mergeHosts(
            localHosts: localHosts,
            localUpdatedAt: state.hostUpdatedAt,
            localTombstones: state.tombstones,
            remoteRecords: remoteHosts,
            remoteTombstones: remoteTombstones,
            localClientUniqueId: localClientUniqueId,
            localClientCert: localClientCert,
            now: now
        )

        let remoteSettings = readRemoteSettings()
        let settingsResult = CloudSyncMerger.mergeSettings(
            localSettings: localSettings,
            localUpdatedAt: state.settingsUpdatedAt,
            remoteRecord: remoteSettings,
            now: now
        )

        var newHostUpdatedAt: [UUID: Date] = [:]
        var newLastSyncedHosts: [UUID: SyncedHostPayload] = [:]
        for (id, record) in hostResult.records {
            newHostUpdatedAt[id] = record.updatedAt
            newLastSyncedHosts[id] = record.host
        }
        state.hostUpdatedAt = newHostUpdatedAt
        state.lastSyncedHosts = newLastSyncedHosts
        state.tombstones = hostResult.tombstones
        state.settingsUpdatedAt = settingsResult.updatedAt
        state.lastSyncedSettings = SyncedSettingsPayload(from: settingsResult.settings)
        settingsStore.saveLocalSyncState(state)

        var pushed = false
        if hostResult.shouldPushRemote {
            writeRemoteHosts(hostResult.records)
            writeRemoteTombstones(hostResult.tombstones)
            pushed = true
        }
        if settingsResult.shouldPushRemote {
            writeRemoteSettings(
                SyncedSettingsRecord(
                    settings: SyncedSettingsPayload(from: settingsResult.settings),
                    updatedAt: settingsResult.updatedAt
                )
            )
            pushed = true
        }
        if pushed {
            _ = backing.synchronize()
        }

        return (hosts: hostResult.hosts, settings: settingsResult.settings)
    }

    func readRemoteHosts() -> [UUID: SyncedHostRecord] {
        guard let data = backing.data(forKey: Self.hostsKey),
              let raw = try? decoder.decode([String: SyncedHostRecord].self, from: data) else {
            return [:]
        }
        var out: [UUID: SyncedHostRecord] = [:]
        for (key, value) in raw {
            if let uuid = UUID(uuidString: key) {
                out[uuid] = value
            }
        }
        return out
    }

    func readRemoteTombstones() -> [UUID: Date] {
        guard let data = backing.data(forKey: Self.tombstonesKey),
              let raw = try? decoder.decode([String: Date].self, from: data) else {
            return [:]
        }
        var out: [UUID: Date] = [:]
        for (key, value) in raw {
            if let uuid = UUID(uuidString: key) {
                out[uuid] = value
            }
        }
        return out
    }

    func readRemoteSettings() -> SyncedSettingsRecord? {
        guard let data = backing.data(forKey: Self.settingsKey),
              let record = try? decoder.decode(SyncedSettingsRecord.self, from: data) else {
            return nil
        }
        return record
    }

    private func writeRemoteHosts(_ records: [UUID: SyncedHostRecord]) {
        var raw: [String: SyncedHostRecord] = [:]
        for (id, record) in records {
            raw[id.uuidString] = record
        }
        if let data = try? encoder.encode(raw) {
            backing.set(data, forKey: Self.hostsKey)
        }
    }

    private func writeRemoteTombstones(_ tombstones: [UUID: Date]) {
        var raw: [String: Date] = [:]
        for (id, date) in tombstones {
            raw[id.uuidString] = date
        }
        if let data = try? encoder.encode(raw) {
            backing.set(data, forKey: Self.tombstonesKey)
        }
    }

    private func writeRemoteSettings(_ record: SyncedSettingsRecord) {
        if let data = try? encoder.encode(record) {
            backing.set(data, forKey: Self.settingsKey)
        }
    }
}
