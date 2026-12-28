import XCTest
@testable import Starlight

final class AppModelTests: XCTestCase {
    func testReaddingExistingHostPreservesPairingCertificateAndMetadata() {
        let existingID = UUID()
        let existing = Host(
            id: existingID,
            name: "Gaming PC",
            address: "192.0.2.10",
            httpPort: 47989,
            httpsPort: 47985,
            uniqueId: "0123456789ABCDEF",
            macAddress: "AA:BB:CC:DD:EE:FF",
            serverCertPEM: "-----BEGIN CERTIFICATE-----\nTEST\n-----END CERTIFICATE-----",
            appVersion: "7.1.431.-1",
            gfeVersion: "3.23.0.74",
            serverCodecModeSupport: 259,
            isPaired: true,
            currentGameId: 0,
            state: .online
        )

        let incoming = Host(
            name: "Gaming PC",
            address: "192.0.2.10",
            httpPort: 47989,
            isPaired: false,
            state: .offline
        )

        let merged = AppModel.mergeReaddedHost(existing: existing, incoming: incoming)
        XCTAssertEqual(merged.id, existingID)
        XCTAssertTrue(merged.isPaired)
        XCTAssertEqual(merged.serverCertPEM, existing.serverCertPEM)
        XCTAssertEqual(merged.macAddress, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(merged.uniqueId, "0123456789ABCDEF")
        XCTAssertEqual(merged.httpsPort, 47985)
        XCTAssertEqual(merged.serverCodecModeSupport, 259)
    }

    @MainActor
    func testRenameHostPreservesConnectionAndPairingAndSurvivesRefresh() async throws {
        final class ServerInfoTransport: HostTransport {
            func send(_ request: HostHTTPRequest) async throws -> Data {
                if request.url.path == "/applist" {
                    return Data("<root status_code=\"200\"></root>".utf8)
                }
                return Data("""
                <root status_code="200">
                  <hostname>SERVER-REPORTED-NAME</hostname>
                  <appversion>7.1.431.-1</appversion>
                  <uniqueid>HOSTUNIQUE000001</uniqueid>
                  <HttpsPort>47984</HttpsPort>
                  <PairStatus>1</PairStatus>
                </root>
                """.utf8)
            }
        }

        let suite = "com.patrickhere.starlight.rename.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.rename.\(UUID().uuidString)")
        defer { identityStore.deleteAll() }

        let certIdentity = try ClientIdentityStore.generateEphemeral(uniqueId: "SERVER0000000099")
        let storedHost = Host(
            name: "SERVER-REPORTED-NAME",
            address: "192.0.2.50",
            httpPort: 47989,
            httpsPort: 47984,
            uniqueId: "HOSTUNIQUE000001",
            macAddress: "AA:BB:CC:DD:EE:11",
            serverCertPEM: certIdentity.certificatePEM,
            appVersion: "7.1.431.-1",
            isPaired: true,
            state: .online
        )
        let store = SettingsStore(defaults: defaults)
        store.saveHosts([storedHost])

        let model = AppModel(
            settingsStore: store,
            identityStore: identityStore,
            transport: ServerInfoTransport()
        )
        model.renameHost(storedHost.id, to: "Living Room PC")

        let renamed = try XCTUnwrap(model.hosts.first)
        XCTAssertEqual(renamed.name, "Living Room PC")
        XCTAssertTrue(renamed.hasCustomName)
        XCTAssertEqual(renamed.address, "192.0.2.50")
        XCTAssertEqual(renamed.httpPort, 47989)
        XCTAssertEqual(renamed.serverCertPEM, certIdentity.certificatePEM)
        XCTAssertEqual(renamed.uniqueId, "HOSTUNIQUE000001")

        await model.refreshHost(storedHost.id)

        let afterRefresh = try XCTUnwrap(model.hosts.first)
        XCTAssertEqual(afterRefresh.name, "Living Room PC")
        XCTAssertTrue(afterRefresh.hasCustomName)
        XCTAssertEqual(afterRefresh.address, "192.0.2.50")
        XCTAssertEqual(afterRefresh.httpPort, 47989)
        XCTAssertEqual(afterRefresh.serverCertPEM, certIdentity.certificatePEM)
        XCTAssertEqual(afterRefresh.uniqueId, "HOSTUNIQUE000001")
        XCTAssertTrue(afterRefresh.isPaired)
    }

    @MainActor
    func testCancelledRefreshAndAppLoadLeaveHostStateAndBannerErrorUnchanged() async throws {
        final class CancellingTransport: HostTransport, @unchecked Sendable {
            var errorToThrow: Error = CancellationError()

            func send(_ request: HostHTTPRequest) async throws -> Data {
                throw errorToThrow
            }
        }

        let suite = "com.patrickhere.starlight.cancel.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.cancel.\(UUID().uuidString)")
        defer { identityStore.deleteAll() }

        let certIdentity = try ClientIdentityStore.generateEphemeral(uniqueId: "SERVER0000000077")
        let host = Host(
            name: "Desk PC",
            address: "192.0.2.60",
            httpPort: 47989,
            httpsPort: 47984,
            uniqueId: "HOSTUNIQUE000077",
            serverCertPEM: certIdentity.certificatePEM,
            appVersion: "7.1.431.-1",
            isPaired: true,
            state: .online
        )
        let store = SettingsStore(defaults: defaults)
        store.saveHosts([host])

        let transport = CancellingTransport()
        let model = AppModel(settingsStore: store, identityStore: identityStore, transport: transport)

        for err in [CancellationError() as Error, StreamError.cancelled] {
            transport.errorToThrow = err
            await model.refreshHost(host.id)
            await model.loadApps(for: host)

            XCTAssertNil(model.bannerError)
            let current = try XCTUnwrap(model.hosts.first)
            XCTAssertTrue(current.isPaired)
            XCTAssertEqual(current.state, .online)
        }
    }

    @MainActor
    func testRefreshHostOnLANWiFiRunsStunOnceAndSkipsCellular() async throws {
        final class RecordingStunLookup: StunExternalAddressLookup, @unchecked Sendable {
            private let lock = NSLock()
            var response: String? = "203.0.113.44"
            private(set) var calls = 0

            func findExternalIPv4(server: StunServerEndpoint, timeout: TimeInterval) async -> String? {
                lock.withLock {
                    calls += 1
                    return response
                }
            }
        }

        final class PathBox: @unchecked Sendable {
            private let lock = NSLock()
            private var value: StreamPathSnapshot
            init(_ initial: StreamPathSnapshot) { self.value = initial }
            var current: StreamPathSnapshot {
                get { lock.withLock { value } }
                set { lock.withLock { value = newValue } }
            }
        }

        final class LANServerInfoTransport: HostTransport {
            func send(_ request: HostHTTPRequest) async throws -> Data {
                if request.url.path == "/applist" {
                    return Data("<root status_code=\"200\"></root>".utf8)
                }
                return Data("""
                <root status_code="200">
                  <hostname>Desk PC</hostname>
                  <appversion>7.1.431.-1</appversion>
                  <uniqueid>HOSTSTUN00000001</uniqueid>
                  <HttpsPort>47984</HttpsPort>
                  <PairStatus>1</PairStatus>
                </root>
                """.utf8)
            }
        }

        let suite = "com.patrickhere.starlight.stun.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.stun.\(UUID().uuidString)")
        defer { identityStore.deleteAll() }

        let certIdentity = try ClientIdentityStore.generateEphemeral(uniqueId: "SERVER0000000088")
        let host = Host(
            name: "Desk PC",
            address: "10.0.0.10",
            httpPort: 47989,
            httpsPort: 47984,
            uniqueId: "HOSTSTUN00000001",
            serverCertPEM: certIdentity.certificatePEM,
            appVersion: "7.1.431.-1",
            isPaired: true,
            state: .unknown
        )
        let store = SettingsStore(defaults: defaults)
        store.saveHosts([host])

        let stun = RecordingStunLookup()
        let pathBox = PathBox(StreamPathSnapshot(isVPN: false, isCellular: true, isWiFiOrWired: false, networkKey: "pdp_ip0"))
        let model = AppModel(
            settingsStore: store,
            identityStore: identityStore,
            transport: LANServerInfoTransport(),
            stunLookup: stun,
            pathProbe: { pathBox.current }
        )

        // Cellular path must never trigger STUN.
        await model.refreshHost(host.id)
        XCTAssertEqual(stun.calls, 0)
        XCTAssertNil(model.hosts.first?.externalAddress)

        // Switch to Wi-Fi LAN: STUN runs once and saves the public address.
        pathBox.current = StreamPathSnapshot(isVPN: false, isCellular: false, isWiFiOrWired: true, networkKey: "en0")
        await model.refreshHost(host.id)
        XCTAssertEqual(stun.calls, 1)
        let saved = try XCTUnwrap(model.hosts.first)
        XCTAssertEqual(saved.externalAddress, HostAddress(address: "203.0.113.44", port: 47989))
        XCTAssertEqual(saved.resolvedExternalAddress?.source, .automatic)
        XCTAssertEqual(saved.endpoints.map(\.address), ["10.0.0.10", "203.0.113.44"])

        // Immediate second refresh on the same network does not re-query STUN.
        await model.refreshHost(host.id)
        XCTAssertEqual(stun.calls, 1)
    }

    @MainActor
    func testRefreshHostWithManualExternalAddressSkipsStunAndKeepsManual() async throws {
        final class RecordingStunLookup: StunExternalAddressLookup, @unchecked Sendable {
            private let lock = NSLock()
            private(set) var calls = 0

            func findExternalIPv4(server: StunServerEndpoint, timeout: TimeInterval) async -> String? {
                lock.withLock { calls += 1 }
                return "203.0.113.99"
            }
        }

        final class LANServerInfoTransport: HostTransport {
            func send(_ request: HostHTTPRequest) async throws -> Data {
                if request.url.path == "/applist" {
                    return Data("<root status_code=\"200\"></root>".utf8)
                }
                return Data("""
                <root status_code="200">
                  <hostname>Desk PC</hostname>
                  <appversion>7.1.431.-1</appversion>
                  <uniqueid>HOSTSTUN00000002</uniqueid>
                  <HttpsPort>47984</HttpsPort>
                  <PairStatus>1</PairStatus>
                </root>
                """.utf8)
            }
        }

        let suite = "com.patrickhere.starlight.stunmanual.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.stunmanual.\(UUID().uuidString)")
        defer { identityStore.deleteAll() }

        let certIdentity = try ClientIdentityStore.generateEphemeral(uniqueId: "SERVER0000000089")
        let host = Host(
            name: "Desk PC",
            address: "10.0.0.10",
            httpPort: 47989,
            httpsPort: 47984,
            uniqueId: "HOSTSTUN00000002",
            serverCertPEM: certIdentity.certificatePEM,
            appVersion: "7.1.431.-1",
            isPaired: true,
            state: .unknown,
            alternateAddresses: [HostAddress(address: "203.0.113.5", port: 47989)]
        )
        let store = SettingsStore(defaults: defaults)
        store.saveHosts([host])

        let stun = RecordingStunLookup()
        let wifi = StreamPathSnapshot(isVPN: false, isCellular: false, isWiFiOrWired: true, networkKey: "en0")
        let model = AppModel(
            settingsStore: store,
            identityStore: identityStore,
            transport: LANServerInfoTransport(),
            stunLookup: stun,
            pathProbe: { wifi }
        )

        await model.refreshHost(host.id)
        XCTAssertEqual(stun.calls, 0)
        let saved = try XCTUnwrap(model.hosts.first)
        XCTAssertNil(saved.externalAddress)
        XCTAssertEqual(saved.resolvedExternalAddress?.endpoint.address, "203.0.113.5")
        XCTAssertEqual(saved.resolvedExternalAddress?.source, .manual)
    }
}
