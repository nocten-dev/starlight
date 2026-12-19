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
