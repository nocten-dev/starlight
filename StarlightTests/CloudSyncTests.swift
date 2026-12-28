import Foundation
import XCTest
@testable import Starlight

final class FakeCloudKeyValueBacking: CloudKeyValueBacking, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Data] = [:]
    private(set) var synchronizeCalls = 0

    func data(forKey key: String) -> Data? {
        lock.withLock { storage[key] }
    }

    func set(_ data: Data?, forKey key: String) {
        lock.withLock {
            if let data {
                storage[key] = data
            } else {
                storage.removeValue(forKey: key)
            }
        }
    }

    func removeObject(forKey key: String) {
        lock.withLock {
            _ = storage.removeValue(forKey: key)
        }
    }

    @discardableResult
    func synchronize() -> Bool {
        lock.withLock {
            synchronizeCalls += 1
            return true
        }
    }

    var allKeys: Set<String> {
        lock.withLock { Set(storage.keys) }
    }
}

final class CloudSyncTests: XCTestCase {
    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "starlight.test.cloudsync.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    func testHostMergeAddsRemoteHostAndPreservesPairedStateWhenIdentityMatches() {
        let hostID = UUID()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let pairedRemote = Host(
            id: hostID,
            name: "Desk PC",
            hasCustomName: true,
            address: "10.0.0.50",
            uniqueId: "PC-01",
            serverCertPEM: "-----BEGIN CERTIFICATE-----\nFAKE\n-----END CERTIFICATE-----",
            isPaired: true,
            pairedWithClientUniqueId: "CLIENT-AAAA"
        )
        let remoteRecords: [UUID: SyncedHostRecord] = [
            hostID: SyncedHostRecord(
                host: SyncedHostPayload(host: pairedRemote, localClientUniqueId: "CLIENT-AAAA"),
                updatedAt: now
            )
        ]

        let matching = CloudSyncMerger.mergeHosts(
            localHosts: [],
            localUpdatedAt: [:],
            localTombstones: [:],
            remoteRecords: remoteRecords,
            remoteTombstones: [:],
            localClientUniqueId: "CLIENT-AAAA",
            now: now
        )
        XCTAssertEqual(matching.hosts.count, 1)
        XCTAssertEqual(matching.hosts[0].name, "Desk PC")
        XCTAssertEqual(matching.hosts[0].serverCertPEM, pairedRemote.serverCertPEM)
        XCTAssertTrue(matching.hosts[0].isPaired)

        let mismatched = CloudSyncMerger.mergeHosts(
            localHosts: [],
            localUpdatedAt: [:],
            localTombstones: [:],
            remoteRecords: remoteRecords,
            remoteTombstones: [:],
            localClientUniqueId: "CLIENT-BBBB",
            now: now
        )
        XCTAssertEqual(mismatched.hosts.count, 1)
        XCTAssertFalse(mismatched.hosts[0].isPaired)
        XCTAssertEqual(mismatched.hosts[0].pairedWithClientUniqueId, "CLIENT-AAAA")
    }

    func testHostMergeConflictingUpdatesKeepNewestTimestampPerHost() {
        let hostA = UUID()
        let hostB = UUID()
        let older = Date(timeIntervalSince1970: 1_700_000_100)
        let newer = Date(timeIntervalSince1970: 1_700_000_200)

        let localA = Host(id: hostA, name: "Old Name A", hasCustomName: true, address: "10.0.0.10")
        let remoteA = Host(id: hostA, name: "New Name A", hasCustomName: true, address: "10.0.0.10")

        let localB = Host(id: hostB, name: "New Name B", hasCustomName: true, address: "10.0.0.20")
        let remoteB = Host(id: hostB, name: "Old Name B", hasCustomName: true, address: "10.0.0.20")

        let result = CloudSyncMerger.mergeHosts(
            localHosts: [localA, localB],
            localUpdatedAt: [hostA: older, hostB: newer],
            localTombstones: [:],
            remoteRecords: [
                hostA: SyncedHostRecord(host: SyncedHostPayload(host: remoteA, localClientUniqueId: nil), updatedAt: newer),
                hostB: SyncedHostRecord(host: SyncedHostPayload(host: remoteB, localClientUniqueId: nil), updatedAt: older)
            ],
            remoteTombstones: [:],
            localClientUniqueId: nil,
            now: newer
        )

        let byID = Dictionary(uniqueKeysWithValues: result.hosts.map { ($0.id, $0) })
        XCTAssertEqual(byID[hostA]?.name, "New Name A")
        XCTAssertEqual(byID[hostB]?.name, "New Name B")
        XCTAssertTrue(result.shouldPushRemote)
    }

    func testHostMergeDeleteTombstoneRemovesOlderHostAcrossDevices() {
        let hostID = UUID()
        let created = Date(timeIntervalSince1970: 1_700_000_100)
        let deleted = Date(timeIntervalSince1970: 1_700_000_200)
        let host = Host(id: hostID, name: "Desk PC", address: "10.0.0.15")

        let result = CloudSyncMerger.mergeHosts(
            localHosts: [host],
            localUpdatedAt: [hostID: created],
            localTombstones: [:],
            remoteRecords: [:],
            remoteTombstones: [hostID: deleted],
            localClientUniqueId: nil,
            now: deleted.addingTimeInterval(60)
        )

        XCTAssertTrue(result.hosts.isEmpty)
        XCTAssertEqual(result.tombstones[hostID], deleted)
    }

    func testHostMergeNewerUpdateBeatsOlderTombstone() {
        let hostID = UUID()
        let deleted = Date(timeIntervalSince1970: 1_700_000_100)
        let readded = Date(timeIntervalSince1970: 1_700_000_300)
        let host = Host(id: hostID, name: "Desk PC", address: "10.0.0.15")

        let result = CloudSyncMerger.mergeHosts(
            localHosts: [host],
            localUpdatedAt: [hostID: readded],
            localTombstones: [:],
            remoteRecords: [:],
            remoteTombstones: [hostID: deleted],
            localClientUniqueId: nil,
            now: readded.addingTimeInterval(10)
        )

        XCTAssertEqual(result.hosts.count, 1)
        XCTAssertNil(result.tombstones[hostID])
    }

    func testTombstoneExpiryPrunesOldTombstones() {
        let oldID = UUID()
        let recentID = UUID()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let expired = now.addingTimeInterval(-(CloudSyncMerger.defaultTombstoneTTL + 3600))
        let fresh = now.addingTimeInterval(-3600)

        let pruned = CloudSyncMerger.pruneTombstones([oldID: expired, recentID: fresh], now: now)
        XCTAssertNil(pruned[oldID])
        XCTAssertEqual(pruned[recentID], fresh)
    }

    func testSettingsMergeLastWriterWinsWhileKeepingPerDeviceValues() {
        let older = Date(timeIntervalSince1970: 1_700_000_100)
        let newer = Date(timeIntervalSince1970: 1_700_000_200)

        var local = StreamSettings.default
        local.resolution = .p1440
        local.fps = FrameRateOption(120)
        local.bitrateKbps = 50_000
        local.hasManualBitrateOverride = true
        local.innerVideo.resolution = .safeArea
        local.innerVideo.fps = FrameRateOption(90)
        local.videoScaling = .fit
        local.controlLayoutConfig.opacity = 0.65
        local.controlLayoutConfig.setLayout(
            OnScreenControlsLayout(placements: [
                .buttonA: OnScreenControlPlacement(id: .buttonA, x: 0.7, y: 0.6, scale: 1.3, isHidden: false)
            ]),
            for: .duoUpright
        )
        local.iCloudSyncEnabled = true
        local.codec = .h264
        local.enableHDR = false
        local.playAudioOnPC = false

        var remoteSource = StreamSettings.default
        remoteSource.resolution = .p720
        remoteSource.fps = FrameRateOption(30)
        remoteSource.videoScaling = .stretch
        remoteSource.codec = .hevc
        remoteSource.enableHDR = true
        remoteSource.fullColorRange = true
        remoteSource.playAudioOnPC = true
        remoteSource.audioChannels = .surround51
        remoteSource.swapABXYButtons = true
        remoteSource.railMode = .always

        let remoteRecord = SyncedSettingsRecord(
            settings: SyncedSettingsPayload(from: remoteSource),
            updatedAt: newer
        )

        let merged = CloudSyncMerger.mergeSettings(
            localSettings: local,
            localUpdatedAt: older,
            remoteRecord: remoteRecord,
            now: newer
        )

        XCTAssertFalse(merged.shouldPushRemote)
        // Synced settings follow remote (newer)
        XCTAssertEqual(merged.settings.codec, .hevc)
        XCTAssertTrue(merged.settings.enableHDR)
        XCTAssertTrue(merged.settings.fullColorRange)
        XCTAssertTrue(merged.settings.playAudioOnPC)
        XCTAssertEqual(merged.settings.audioChannels, .surround51)
        XCTAssertTrue(merged.settings.swapABXYButtons)
        XCTAssertEqual(merged.settings.railMode, .always)

        // Device-shaped settings remain local
        XCTAssertEqual(merged.settings.resolution, .p1440)
        XCTAssertEqual(merged.settings.fps, FrameRateOption(120))
        XCTAssertEqual(merged.settings.bitrateKbps, 50_000)
        XCTAssertEqual(merged.settings.innerVideo.resolution, .safeArea)
        XCTAssertEqual(merged.settings.innerVideo.fps, FrameRateOption(90))
        XCTAssertEqual(merged.settings.videoScaling, .fit)
        XCTAssertEqual(merged.settings.controlLayoutConfig, local.controlLayoutConfig)
        XCTAssertTrue(merged.settings.iCloudSyncEnabled)
    }

    func testSyncDisabledStopsReadingAndWritingKVS() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let backing = FakeCloudKeyValueBacking()
        let settingsStore = SettingsStore(defaults: defaults)
        let syncStore = CloudSyncStore(backing: backing, settingsStore: settingsStore)

        var settings = StreamSettings.default
        settings.iCloudSyncEnabled = false
        settings.codec = .av1

        let host = Host(name: "Local PC", address: "10.0.0.44")
        syncStore.recordLocalHostsChanged(hosts: [host], localClientUniqueId: "CLIENT-1", syncEnabled: false)
        syncStore.recordLocalSettingsChanged(settings, syncEnabled: false)

        XCTAssertTrue(backing.allKeys.isEmpty)
        XCTAssertEqual(backing.synchronizeCalls, 0)
        XCTAssertNil(syncStore.syncNow(localHosts: [host], localSettings: settings, localClientUniqueId: "CLIENT-1"))
    }

    func testTwoDevicesSyncAddRenameDeleteAndSettingsThroughSharedFakeKVS() {
        let (defaultsA, suiteA) = makeDefaults()
        let (defaultsB, suiteB) = makeDefaults()
        defer {
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
        }

        let sharedKVS = FakeCloudKeyValueBacking()
        let syncA = CloudSyncStore(backing: sharedKVS, settingsStore: SettingsStore(defaults: defaultsA))
        let syncB = CloudSyncStore(backing: sharedKVS, settingsStore: SettingsStore(defaults: defaultsB))
        let sharedIdentityUID = "0123456789ABCDEF"

        let t1 = Date(timeIntervalSince1970: 1_700_001_000)
        let pc = Host(
            name: "Workstation",
            hasCustomName: true,
            address: "10.0.0.25",
            uniqueId: "HOST-99",
            serverCertPEM: "-----BEGIN CERTIFICATE-----\nCERT\n-----END CERTIFICATE-----",
            isPaired: true,
            pairedWithClientUniqueId: sharedIdentityUID
        )
        var settingsA = StreamSettings.default
        settingsA.enableHDR = true
        settingsA.resolution = .p4k

        syncA.recordLocalHostsChanged(hosts: [pc], localClientUniqueId: sharedIdentityUID, syncEnabled: true, now: t1)
        syncA.recordLocalSettingsChanged(settingsA, syncEnabled: true, now: t1)

        // Device B launches with its own per-device resolution and merges from shared KVS
        var settingsB = StreamSettings.default
        settingsB.resolution = .p1080
        let t2 = t1.addingTimeInterval(30)
        let mergedOnB = syncB.syncNow(
            localHosts: [],
            localSettings: settingsB,
            localClientUniqueId: sharedIdentityUID,
            now: t2
        )
        XCTAssertEqual(mergedOnB?.hosts.count, 1)
        XCTAssertEqual(mergedOnB?.hosts.first?.id, pc.id)
        XCTAssertEqual(mergedOnB?.hosts.first?.isPaired, true)
        XCTAssertEqual(mergedOnB?.settings.enableHDR, true)
        XCTAssertEqual(mergedOnB?.settings.resolution, .p1080)

        // Device B deletes the host, then Device A syncs and drops it
        let t3 = t2.addingTimeInterval(30)
        syncB.recordLocalHostsChanged(
            hosts: [],
            removedHostIDs: [pc.id],
            localClientUniqueId: sharedIdentityUID,
            syncEnabled: true,
            now: t3
        )
        let mergedOnA = syncA.syncNow(
            localHosts: [pc],
            localSettings: settingsA,
            localClientUniqueId: sharedIdentityUID,
            now: t3.addingTimeInterval(5)
        )
        XCTAssertEqual(mergedOnA?.hosts.isEmpty, true)
    }

    func testLegacyStreamSettingsDecodeWithICloudSyncEnabledByDefault() throws {
        let json = """
        {
          "resolution": "fullNative",
          "customWidth": 1920,
          "customHeight": 1080,
          "fps": 60,
          "bitrateKbps": 20000,
          "codec": "auto",
          "enableHDR": false,
          "framePacing": "lowestLatency",
          "videoScaling": "fill",
          "touchMode": "trackpad",
          "onScreenControls": "auto",
          "multiController": true,
          "swapABXYButtons": false,
          "optimizeGameSettings": true,
          "playAudioOnPC": false,
          "audioChannels": "stereo",
          "showStatsOverlay": false
        }
        """
        let decoded = try JSONDecoder().decode(StreamSettings.self, from: Data(json.utf8))
        XCTAssertTrue(decoded.iCloudSyncEnabled)
    }

    @MainActor
    func testAppModelSyncsPairedHostRenameDeleteAndRespectsSyncToggle() throws {
        let (defaultsPhone, suitePhone) = makeDefaults()
        let (defaultsPad, suitePad) = makeDefaults()
        let service = "com.patrickhere.starlight.model.\(UUID().uuidString)"
        let sharedIdentity = ClientIdentityStore(service: service)
        defer {
            defaultsPhone.removePersistentDomain(forName: suitePhone)
            defaultsPad.removePersistentDomain(forName: suitePad)
            sharedIdentity.deleteAll()
        }

        _ = try sharedIdentity.loadOrCreate()
        let sharedKVS = FakeCloudKeyValueBacking()

        let phone = AppModel(
            settingsStore: SettingsStore(defaults: defaultsPhone),
            identityStore: sharedIdentity,
            cloudBacking: sharedKVS
        )
        let ipad = AppModel(
            settingsStore: SettingsStore(defaults: defaultsPad),
            identityStore: sharedIdentity,
            isPadDevice: true,
            cloudBacking: sharedKVS
        )

        var padInitial = ipad.settings
        padInitial.resolution = .p1080
        padInitial.videoScaling = .fit
        ipad.updateSettings(padInitial)

        var host = Host(name: "Gaming PC", address: "10.0.0.77")
        phone.saveOrUpdateHost(host)
        let info = ServerInfo(
            hostname: "Gaming PC",
            appVersion: "7.1.431.-1",
            gfeVersion: "3.23.0.74",
            uniqueId: "PC-UID-77",
            macAddress: "AA:BB:CC:DD:EE:77",
            pairStatus: true,
            currentGameId: 0,
            httpsPort: 47984,
            externalPort: nil,
            externalAddress: nil,
            state: "SUNSHINE_SERVER_FREE",
            serverCodecModeSupport: Int(SCM_H264 | SCM_HEVC),
            maxLumaPixelsHEVC: 0
        )
        phone.completePairing(
            for: host.id,
            outcome: PairingOutcome(
                serverInfo: info,
                serverCertPEM: "-----BEGIN CERTIFICATE-----\nPINNED\n-----END CERTIFICATE-----"
            )
        )

        var phoneSettings = phone.settings
        phoneSettings.enableHDR = true
        phoneSettings.codec = .hevc
        phoneSettings.resolution = .p4k
        phone.updateSettings(phoneSettings)

        ipad.syncWithCloud()
        XCTAssertEqual(ipad.hosts.count, 1)
        XCTAssertEqual(ipad.hosts[0].id, host.id)
        XCTAssertTrue(ipad.hosts[0].isPaired)
        XCTAssertEqual(ipad.hosts[0].serverCertPEM, "-----BEGIN CERTIFICATE-----\nPINNED\n-----END CERTIFICATE-----")
        XCTAssertTrue(ipad.settings.enableHDR)
        XCTAssertEqual(ipad.settings.codec, .hevc)
        XCTAssertEqual(ipad.settings.resolution, .p1080)
        XCTAssertEqual(ipad.settings.videoScaling, .fit)

        phone.renameHost(host.id, to: "Office Rig")
        ipad.syncWithCloud()
        XCTAssertEqual(ipad.hosts[0].name, "Office Rig")

        var padOff = ipad.settings
        padOff.iCloudSyncEnabled = false
        ipad.updateSettings(padOff)

        host = phone.hosts[0]
        phone.removeHost(host)
        ipad.syncWithCloud()
        XCTAssertEqual(ipad.hosts.count, 1)

        var padOn = ipad.settings
        padOn.iCloudSyncEnabled = true
        ipad.updateSettings(padOn)
        XCTAssertTrue(ipad.hosts.isEmpty)
    }
}
