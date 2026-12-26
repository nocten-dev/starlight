import XCTest
@testable import Starlight

final class StreamNetworkPolicyTests: XCTestCase {
    func testLANKeepsTheFullPacketSizeAndAutoDetection() {
        let profile = StreamNetworkPolicy.profile(onVPN: false)
        XCTAssertEqual(profile.packetSize, 1392)
        XCTAssertEqual(profile.streamingRemotely, Int32(STREAM_CFG_AUTO))
    }

    func testVPNForcesRemoteModeAndAPacketThatFitsAWireGuardMTU() {
        let profile = StreamNetworkPolicy.profile(onVPN: true)
        XCTAssertEqual(profile.packetSize, 1024)
        XCTAssertEqual(profile.streamingRemotely, Int32(STREAM_CFG_REMOTE))
        XCTAssertLessThan(Int(profile.packetSize) + 100, 1420)
    }

    private final class ProbeCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        func hit() { lock.withLock { count += 1 } }
    }

    func testAutomaticFollowsWhatTheProbeFinds() async {
        let onVPN = await StreamNetworkPolicy.profile(mode: .automatic) { true }
        let offVPN = await StreamNetworkPolicy.profile(mode: .automatic) { false }
        XCTAssertEqual(onVPN, .tunnel)
        XCTAssertEqual(offVPN, .lan)
    }

    func testAnExplicitModeWinsOverTheProbeAndNeverRunsIt() async {
        let probes = ProbeCounter()
        let remote = await StreamNetworkPolicy.profile(mode: .remote) { probes.hit(); return false }
        let local = await StreamNetworkPolicy.profile(mode: .localNetwork) { probes.hit(); return true }
        XCTAssertEqual(remote, .tunnel)
        XCTAssertEqual(local, .lan)
        XCTAssertEqual(probes.value, 0)
    }

    func testSettingsSavedBeforeTheNetworkModeExistedDecodeAsAutomatic() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(StreamSettings.default)) as? [String: Any])
        json.removeValue(forKey: "networkMode")
        let decoded = try JSONDecoder().decode(StreamSettings.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded.networkMode, .automatic)
    }

    func testTheChosenNetworkModeSurvivesEncodeAndDecode() throws {
        var settings = StreamSettings.default
        settings.networkMode = .remote
        let back = try JSONDecoder().decode(StreamSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(back.networkMode, .remote)
    }

    func testATunnelInterfaceOnAnOtherTypePathMeansVPN() {
        XCTAssertTrue(StreamNetworkPolicy.isVPN(interfaceNames: ["pdp_ip0", "utun4"], usesOtherInterfaceType: true))
        XCTAssertTrue(StreamNetworkPolicy.isVPN(interfaceNames: ["en0", "ipsec0"], usesOtherInterfaceType: true))
    }

    func testPlainWiFiOrCellularIsNotVPN() {
        XCTAssertFalse(StreamNetworkPolicy.isVPN(interfaceNames: ["en0"], usesOtherInterfaceType: false))
        XCTAssertFalse(StreamNetworkPolicy.isVPN(interfaceNames: ["pdp_ip0"], usesOtherInterfaceType: false))
    }

    func testIdleSystemTunnelsDoNotCountWhenThePathDoesNotUseThem() {
        XCTAssertFalse(StreamNetworkPolicy.isVPN(interfaceNames: ["en0", "utun2"], usesOtherInterfaceType: false))
        XCTAssertFalse(StreamNetworkPolicy.isVPN(interfaceNames: ["en0"], usesOtherInterfaceType: true))
    }

    func testStunPolicyRunsOnlyOnLANWiFiWithoutTunnelOrManualAddressAndRespectsInterval() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let wifi = StreamPathSnapshot(isVPN: false, isCellular: false, isWiFiOrWired: true, networkKey: "en0")
        let cellular = StreamPathSnapshot(isVPN: false, isCellular: true, isWiFiOrWired: false, networkKey: "pdp_ip0")
        let vpn = StreamPathSnapshot(isVPN: true, isCellular: false, isWiFiOrWired: true, networkKey: "en0,utun4")
        let lanEndpoint = HostAddress(address: "10.0.0.10", port: 47989)
        let wanEndpoint = HostAddress(address: "203.0.113.10", port: 47989)

        let lanHost = Host(name: "Desk PC", address: "10.0.0.10")
        XCTAssertTrue(
            StunExternalAddressPolicy.shouldRun(
                host: lanHost,
                reachedEndpoint: lanEndpoint,
                networkMode: .automatic,
                path: wifi,
                now: now
            )
        )
        XCTAssertFalse(
            StunExternalAddressPolicy.shouldRun(
                host: lanHost,
                reachedEndpoint: wanEndpoint,
                networkMode: .automatic,
                path: wifi,
                now: now
            )
        )
        XCTAssertFalse(
            StunExternalAddressPolicy.shouldRun(
                host: lanHost,
                reachedEndpoint: lanEndpoint,
                networkMode: .remote,
                path: wifi,
                now: now
            )
        )
        XCTAssertFalse(
            StunExternalAddressPolicy.shouldRun(
                host: lanHost,
                reachedEndpoint: lanEndpoint,
                networkMode: .automatic,
                path: vpn,
                now: now
            )
        )
        XCTAssertFalse(
            StunExternalAddressPolicy.shouldRun(
                host: lanHost,
                reachedEndpoint: lanEndpoint,
                networkMode: .automatic,
                path: cellular,
                now: now
            )
        )

        let manualHost = Host(
            name: "Desk PC",
            address: "10.0.0.10",
            alternateAddresses: [HostAddress(address: "203.0.113.5", port: 47989)]
        )
        XCTAssertFalse(
            StunExternalAddressPolicy.shouldRun(
                host: manualHost,
                reachedEndpoint: lanEndpoint,
                networkMode: .automatic,
                path: wifi,
                now: now
            )
        )

        var recentlyChecked = lanHost
        recentlyChecked.lastStunLookupAt = now.addingTimeInterval(-3600)
        XCTAssertFalse(
            StunExternalAddressPolicy.shouldRun(
                host: recentlyChecked,
                reachedEndpoint: lanEndpoint,
                networkMode: .automatic,
                path: wifi,
                now: now,
                networkChanged: false
            )
        )
        XCTAssertTrue(
            StunExternalAddressPolicy.shouldRun(
                host: recentlyChecked,
                reachedEndpoint: lanEndpoint,
                networkMode: .automatic,
                path: wifi,
                now: now,
                networkChanged: true
            )
        )

        var stale = lanHost
        stale.lastStunLookupAt = now.addingTimeInterval(-StunExternalAddressPolicy.minimumRefreshInterval - 1)
        XCTAssertTrue(
            StunExternalAddressPolicy.shouldRun(
                host: stale,
                reachedEndpoint: lanEndpoint,
                networkMode: .automatic,
                path: wifi,
                now: now
            )
        )
    }

    func testStunPolicyFiltersPrivateCGNATLoopbackLinkLocalAndConvertsNetworkOrder() {
        for valid in ["203.0.113.1", "203.0.113.42", "100.63.255.255", "100.128.0.0", "172.15.255.255", "172.32.0.1"] {
            XCTAssertEqual(StunExternalAddressPolicy.filterPublicIPv4(valid), valid, valid)
        }

        for rejected in [
            "10.0.0.1",
            "172.16.0.1",
            "172.31.255.254",
            "192.168.1.5",
            "100.64.0.1",
            "100.127.255.254",
            "127.0.0.1",
            "169.254.1.1",
            "0.0.0.0",
            "224.0.0.1",
            "255.255.255.255",
            "not-an-ip",
            "203.0.113.999"
        ] {
            XCTAssertNil(StunExternalAddressPolicy.filterPublicIPv4(rejected), rejected)
        }

        // 203.0.113.9 in network byte order
        let networkOrder = UInt32(0xCB007109).bigEndian
        XCTAssertEqual(StunExternalAddressPolicy.ipv4String(fromNetworkOrder: networkOrder), "203.0.113.9")
    }

    func testStunApplyResultStoresPublicIPAndNeverOverwritesManual() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var lanHost = Host(name: "Desk PC", address: "10.0.0.10")

        XCTAssertFalse(StunExternalAddressPolicy.applyResult("100.64.10.2", port: 47989, to: &lanHost, now: now))
        XCTAssertNil(lanHost.externalAddress)
        XCTAssertEqual(lanHost.lastStunLookupAt, now)

        XCTAssertTrue(StunExternalAddressPolicy.applyResult("203.0.113.42", port: 47989, to: &lanHost, now: now))
        XCTAssertEqual(lanHost.externalAddress, HostAddress(address: "203.0.113.42", port: 47989))

        var manualHost = Host(
            name: "Desk PC",
            address: "10.0.0.10",
            alternateAddresses: [HostAddress(address: "203.0.113.5", port: 47989)]
        )
        XCTAssertFalse(StunExternalAddressPolicy.applyResult("203.0.113.42", port: 47989, to: &manualHost, now: now))
        XCTAssertNil(manualHost.externalAddress)
        XCTAssertEqual(manualHost.resolvedExternalAddress?.endpoint.address, "203.0.113.5")
        XCTAssertEqual(manualHost.resolvedExternalAddress?.source, .manual)
    }
}
