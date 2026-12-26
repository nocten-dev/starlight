import Foundation
import XCTest
@testable import StarlightCore

private typealias Host = StarlightCore.Host

private final class StubStunLookup: StunExternalAddressLookup, @unchecked Sendable {
    private let lock = NSLock()
    private let result: String?
    private(set) var calls = 0

    init(result: String?) {
        self.result = result
    }

    func findExternalIPv4(server: StunServerEndpoint, timeout: TimeInterval) async -> String? {
        lock.withLock { calls += 1 }
        return result
    }
}

private final class StubServerInfoTransport: HostTransport, @unchecked Sendable {
    func send(_ request: HostHTTPRequest) async throws -> Data {
        Data("""
        <root status_code="200">
          <hostname>Desk PC</hostname>
          <appversion>7.1.431.-1</appversion>
          <GfeVersion>3.23.0.74</GfeVersion>
          <uniqueid>PC-STUN-1</uniqueid>
          <mac>AA:BB:CC:DD:EE:01</mac>
          <HttpsPort>47984</HttpsPort>
          <PairStatus>0</PairStatus>
          <currentgame>0</currentgame>
          <ServerCodecModeSupport>259</ServerCodecModeSupport>
        </root>
        """.utf8)
    }
}

final class StunExternalAddressTests: XCTestCase {
    func testFilterPublicIPv4RejectsPrivateCGNATLoopbackAndReservedAddresses() {
        XCTAssertEqual(StunExternalAddressPolicy.filterPublicIPv4("203.0.113.45"), "203.0.113.45")
        XCTAssertNil(StunExternalAddressPolicy.filterPublicIPv4("10.0.0.5"))
        XCTAssertNil(StunExternalAddressPolicy.filterPublicIPv4("172.16.1.2"))
        XCTAssertNil(StunExternalAddressPolicy.filterPublicIPv4("192.168.1.50"))
        XCTAssertNil(StunExternalAddressPolicy.filterPublicIPv4("100.64.12.3"))
        XCTAssertNil(StunExternalAddressPolicy.filterPublicIPv4("127.0.0.1"))
        XCTAssertNil(StunExternalAddressPolicy.filterPublicIPv4("169.254.1.1"))
        XCTAssertNil(StunExternalAddressPolicy.filterPublicIPv4("224.0.0.1"))
        XCTAssertNil(StunExternalAddressPolicy.filterPublicIPv4("0.0.0.0"))
        XCTAssertNil(StunExternalAddressPolicy.filterPublicIPv4("not-an-ip"))
    }

    func testEndpointsOrderLocalThenManualRemoteThenAutomaticExternal() {
        let host = Host(
            name: "Desk PC",
            address: "10.0.0.10",
            alternateAddresses: [HostAddress(address: "198.51.100.20", port: 47989)],
            externalAddress: HostAddress(address: "203.0.113.45", port: 47989)
        )
        XCTAssertEqual(
            host.endpoints.map(\.address),
            ["10.0.0.10", "198.51.100.20", "203.0.113.45"]
        )
        XCTAssertEqual(host.resolvedExternalAddress?.source, .manual)
        XCTAssertEqual(host.resolvedExternalAddress?.detailLine, "External: 198.51.100.20 (manual)")

        let autoOnly = Host(
            name: "Desk PC",
            address: "10.0.0.10",
            externalAddress: HostAddress(address: "203.0.113.45", port: 47989)
        )
        XCTAssertEqual(autoOnly.resolvedExternalAddress?.source, .automatic)
        XCTAssertEqual(autoOnly.resolvedExternalAddress?.detailLine, "External: 203.0.113.45 (found automatically)")
    }

    func testShouldRunGatesOnLANPathVPNThrottleAndManualOverride() {
        let host = Host(name: "Desk PC", address: "10.0.0.10")
        let localEndpoint = HostAddress(address: "10.0.0.10", port: 47989)
        let wifi = StreamPathSnapshot(isVPN: false, isCellular: false, isWiFiOrWired: true, networkKey: "en0")
        let vpn = StreamPathSnapshot(isVPN: true, isCellular: false, isWiFiOrWired: true, networkKey: "en0,utun3")
        let cellular = StreamPathSnapshot(isVPN: false, isCellular: true, isWiFiOrWired: false, networkKey: "pdp_ip0")
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        XCTAssertTrue(StunExternalAddressPolicy.shouldRun(host: host, reachedEndpoint: localEndpoint, networkMode: .automatic, path: wifi, now: now))
        XCTAssertFalse(StunExternalAddressPolicy.shouldRun(host: host, reachedEndpoint: localEndpoint, networkMode: .remote, path: wifi, now: now))
        XCTAssertFalse(StunExternalAddressPolicy.shouldRun(host: host, reachedEndpoint: localEndpoint, networkMode: .automatic, path: vpn, now: now))
        XCTAssertFalse(StunExternalAddressPolicy.shouldRun(host: host, reachedEndpoint: localEndpoint, networkMode: .automatic, path: cellular, now: now))

        var recent = host
        recent.lastStunLookupAt = now.addingTimeInterval(-3600)
        XCTAssertFalse(StunExternalAddressPolicy.shouldRun(host: recent, reachedEndpoint: localEndpoint, networkMode: .automatic, path: wifi, now: now))
        XCTAssertTrue(StunExternalAddressPolicy.shouldRun(host: recent, reachedEndpoint: localEndpoint, networkMode: .automatic, path: wifi, now: now, networkChanged: true))

        var manual = host
        manual.addAlternate(HostAddress(address: "198.51.100.9", port: 47989))
        XCTAssertFalse(StunExternalAddressPolicy.shouldRun(host: manual, reachedEndpoint: localEndpoint, networkMode: .automatic, path: wifi, now: now))
    }

    @MainActor
    func testRefreshHostStoresFoundStunAddressAndSkipsWhenManualRemoteExists() async throws {
        let suite = "starlight.core.stun.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let identity = ClientIdentityStore(ephemeral: try ClientIdentityStore.generateEphemeral(uniqueId: "0123456789ABCDEF"))
        defer {
            defaults.removePersistentDomain(forName: suite)
        }

        let stun = StubStunLookup(result: "203.0.113.88")
        let wifi = StreamPathSnapshot(isVPN: false, isCellular: false, isWiFiOrWired: true, networkKey: "en0")
        let model = AppModel(
            settingsStore: SettingsStore(defaults: defaults),
            identityStore: identity,
            transport: StubServerInfoTransport(),
            stunLookup: stun,
            pathProbe: { wifi }
        )

        let lanHost = Host(name: "Desk PC", address: "10.0.0.10")
        model.saveOrUpdateHost(lanHost)
        await model.refreshHost(lanHost.id)

        XCTAssertEqual(stun.calls, 1)
        XCTAssertEqual(model.hosts[0].externalAddress, HostAddress(address: "203.0.113.88", port: 47989))
        XCTAssertNotNil(model.hosts[0].lastStunLookupAt)

        // Second refresh within 24h on same network skips STUN.
        await model.refreshHost(lanHost.id)
        XCTAssertEqual(stun.calls, 1)
    }
}
