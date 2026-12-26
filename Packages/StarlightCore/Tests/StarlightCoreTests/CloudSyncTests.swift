import Foundation
import Security
import XCTest
@testable import StarlightCore

private typealias Host = StarlightCore.Host

private final class FakeCloudKeyValueBacking: CloudKeyValueBacking, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Data] = [:]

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
        lock.withLock { _ = storage.removeValue(forKey: key) }
    }

    @discardableResult
    func synchronize() -> Bool {
        true
    }
}

final class CloudSyncTests: XCTestCase {
    func testHostAddUpdateDeleteAndConflictResolution() {
        let idA = UUID()
        let idB = UUID()
        let t0 = Date(timeIntervalSince1970: 1_000)
        let t1 = Date(timeIntervalSince1970: 1_100)
        let t2 = Date(timeIntervalSince1970: 1_200)

        let hostA = Host(id: idA, name: "Desk PC", address: "10.0.0.10", isPaired: true, pairedWithClientUniqueId: "UID1")
        let hostB = Host(id: idB, name: "Living Room", address: "10.0.0.20", isPaired: false)

        var remoteHostA = hostA
        remoteHostA.name = "Desk PC Renamed"
        let remoteRecords: [UUID: SyncedHostRecord] = [
            idA: SyncedHostRecord(host: SyncedHostPayload(host: remoteHostA, localClientUniqueId: "UID1"), updatedAt: t2),
            idB: SyncedHostRecord(host: SyncedHostPayload(host: hostB, localClientUniqueId: "UID1"), updatedAt: t0)
        ]

        let result = CloudSyncMerger.mergeHosts(
            localHosts: [hostA],
            localUpdatedAt: [idA: t1],
            localTombstones: [idB: t1],
            remoteRecords: remoteRecords,
            remoteTombstones: [:],
            localClientUniqueId: "UID1",
            now: t2
        )

        XCTAssertEqual(result.hosts.map(\.id), [idA])
        XCTAssertEqual(result.hosts.first?.name, "Desk PC Renamed")
        XCTAssertEqual(result.hosts.first?.isPaired, true)
        XCTAssertNotNil(result.tombstones[idB])
    }

    func testPairedFlagOnlyAppliesWhenClientUniqueIDMatches() {
        let host = Host(name: "Desk PC", address: "10.0.0.10", isPaired: true, pairedWithClientUniqueId: "UID-A")
        let payload = SyncedHostPayload(host: host, localClientUniqueId: "UID-A")

        let sameClient = payload.toHost(existingLocal: nil, localClientUniqueId: "uid-a")
        XCTAssertTrue(sameClient.isPaired)

        let otherClient = payload.toHost(existingLocal: nil, localClientUniqueId: "UID-B")
        XCTAssertFalse(otherClient.isPaired)

        let noClient = payload.toHost(existingLocal: nil, localClientUniqueId: nil)
        XCTAssertFalse(noClient.isPaired)
    }

    func testTombstoneExpiresAfterNinetyDays() {
        let id = UUID()
        let deletedAt = Date(timeIntervalSince1970: 1_000)
        let after91Days = deletedAt.addingTimeInterval(91 * 86_400)
        let pruned = CloudSyncMerger.pruneTombstones([id: deletedAt], now: after91Days)
        XCTAssertTrue(pruned.isEmpty)
    }

    func testSettingsSyncPreservesPerDeviceResolutionScalingAndWindowPreference() {
        var local = StreamSettings.default
        local.resolution = .p1440
        local.fps = .fps120
        local.bitrateKbps = 40_000
        local.hasManualBitrateOverride = true
        local.videoScaling = .fit
        local.openStreamInNewWindow = true
        local.codec = .h264
        local.swapABXYButtons = false

        var remote = StreamSettings.default
        remote.resolution = .p720
        remote.fps = .fps30
        remote.bitrateKbps = 5_000
        remote.hasManualBitrateOverride = true
        remote.videoScaling = .stretch
        remote.openStreamInNewWindow = false
        remote.codec = .hevc
        remote.swapABXYButtons = true
        remote.audioChannels = .surround51

        let t1 = Date(timeIntervalSince1970: 2_000)
        let t2 = Date(timeIntervalSince1970: 2_500)
        let merged = CloudSyncMerger.mergeSettings(
            localSettings: local,
            localUpdatedAt: t1,
            remoteRecord: SyncedSettingsRecord(settings: SyncedSettingsPayload(from: remote), updatedAt: t2),
            now: t2
        )

        XCTAssertEqual(merged.settings.codec, .hevc)
        XCTAssertEqual(merged.settings.swapABXYButtons, true)
        XCTAssertEqual(merged.settings.audioChannels, .surround51)
        XCTAssertEqual(merged.settings.resolution, .p1440)
        XCTAssertEqual(merged.settings.fps, .fps120)
        XCTAssertEqual(merged.settings.bitrateKbps, 40_000)
        XCTAssertEqual(merged.settings.videoScaling, .fit)
        XCTAssertEqual(merged.settings.openStreamInNewWindow, true)
    }

    @MainActor
    func testTwoAppModelsSyncHostsAndSettingsAndRespectSyncToggle() throws {
        let suiteA = "starlight.core.sync.a.\(UUID().uuidString)"
        let suiteB = "starlight.core.sync.b.\(UUID().uuidString)"
        let defaultsA = UserDefaults(suiteName: suiteA)!
        let defaultsB = UserDefaults(suiteName: suiteB)!
        defer {
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
        }

        let sharedCloud = FakeCloudKeyValueBacking()
        let sharedMaterial = try ClientIdentityStore.generateEphemeral(uniqueId: "ABCDEF0123456789")
        let modelA = AppModel(
            settingsStore: SettingsStore(defaults: defaultsA),
            identityStore: ClientIdentityStore(ephemeral: sharedMaterial),
            cloudBacking: sharedCloud
        )
        let modelB = AppModel(
            settingsStore: SettingsStore(defaults: defaultsB),
            identityStore: ClientIdentityStore(ephemeral: sharedMaterial),
            cloudBacking: sharedCloud
        )

        var settingsB = modelB.settings
        settingsB.openStreamInNewWindow = true
        settingsB.resolution = .p1440
        modelB.updateSettings(settingsB)

        let t0 = Date(timeIntervalSince1970: 10_000)
        modelA.syncWithCloud(now: t0)
        modelB.syncWithCloud(now: t0.addingTimeInterval(1))

        let host = Host(name: "Desk PC", address: "10.0.0.10", isPaired: true, pairedWithClientUniqueId: sharedMaterial.uniqueId)
        modelA.saveOrUpdateHost(host)

        var updatedA = modelA.settings
        updatedA.codec = .av1
        updatedA.playAudioOnPC = true
        modelA.updateSettings(updatedA)

        modelB.syncWithCloud(now: Date().addingTimeInterval(5))
        XCTAssertEqual(modelB.hosts.count, 1)
        XCTAssertEqual(modelB.hosts.first?.name, "Desk PC")
        XCTAssertEqual(modelB.hosts.first?.isPaired, true)
        XCTAssertEqual(modelB.settings.codec, .av1)
        XCTAssertEqual(modelB.settings.playAudioOnPC, true)
        XCTAssertEqual(modelB.settings.openStreamInNewWindow, true)
        XCTAssertEqual(modelB.settings.resolution, .p1440)

        var disabledB = modelB.settings
        disabledB.iCloudSyncEnabled = false
        modelB.updateSettings(disabledB)

        modelA.removeHost(host)
        modelB.syncWithCloud(now: Date().addingTimeInterval(10))
        XCTAssertEqual(modelB.hosts.count, 1)

        var reenabledB = modelB.settings
        reenabledB.iCloudSyncEnabled = true
        modelB.updateSettings(reenabledB)
        XCTAssertTrue(modelB.hosts.isEmpty)
    }

    func testClientIdentityKeychainAttributesUseSecKeyRefAndSynchronizable() throws {
        let service = "com.patrickhere.starlight.core.attrtest"
        let ephemeral = try ClientIdentityStore.generateEphemeral(uniqueId: "0123456789ABCDEF")
        let cert = try XCTUnwrap(SecCertificateCreateWithData(nil, ephemeral.certificateDER as CFData))

        let uidAttrs = ClientIdentityStore.uniqueIdAddAttributes(service: service, uniqueId: ephemeral.uniqueId)
        XCTAssertEqual(uidAttrs[kSecAttrSynchronizable] as? Bool, true)
        XCTAssertEqual(uidAttrs[kSecAttrAccessible] as? String, kSecAttrAccessibleAfterFirstUnlock as String)

        let keyParams = ClientIdentityStore.privateKeyGenerationParameters(service: service)
        let privateKeyAttrs = try XCTUnwrap(keyParams[kSecPrivateKeyAttrs] as? [CFString: Any])
        XCTAssertEqual(privateKeyAttrs[kSecAttrSynchronizable] as? Bool, true)
        XCTAssertEqual(privateKeyAttrs[kSecAttrAccessible] as? String, kSecAttrAccessibleAfterFirstUnlock as String)

        let importAttrs = ClientIdentityStore.privateKeyImportAttributes(service: service, privateKey: ephemeral.privateKey)
        XCTAssertEqual(importAttrs[kSecAttrSynchronizable] as? Bool, true)
        XCTAssertEqual(importAttrs[kSecAttrAccessible] as? String, kSecAttrAccessibleAfterFirstUnlock as String)
        XCTAssertNotNil(importAttrs[kSecValueRef])
        XCTAssertNil(importAttrs[kSecValueData])

        let certAttrs = ClientIdentityStore.certificateAddAttributes(service: service, certificate: cert)
        XCTAssertEqual(certAttrs[kSecAttrSynchronizable] as? Bool, true)
        XCTAssertEqual(certAttrs[kSecAttrAccessible] as? String, kSecAttrAccessibleAfterFirstUnlock as String)

        let idQuery = ClientIdentityStore.identityQueryAttributes()
        XCTAssertEqual(idQuery[kSecAttrSynchronizable] as? String, kSecAttrSynchronizableAny as String)
    }
}
