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
}
