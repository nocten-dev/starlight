import XCTest
@testable import Starlight

final class WakeOnLANTests: XCTestCase {
    func testTargetPortsIncludeAllMoonlightWakePorts() {
        XCTAssertEqual(WakeOnLAN.targetPorts, [9, 47009, 47998, 47999, 48000, 48001, 48002, 48010])
    }

    func testMagicPacketFormat() {
        guard let packet = WakeOnLAN.magicPacket(macAddress: "AA:BB:CC:DD:EE:FF") else {
            return XCTFail("Expected valid magic packet")
        }
        XCTAssertEqual(packet.count, 102)
        XCTAssertEqual(Array(packet.prefix(6)), [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])
        for index in 0..<16 {
            let start = 6 + index * 6
            XCTAssertEqual(Array(packet[start..<(start + 6)]), [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF])
        }
    }

    func testTargetAddressesPrioritizeUnicastAndDeduplicateSubnetBroadcasts() {
        let targets = WakeOnLAN.targetAddresses(
            for: "192.168.1.42",
            subnetBroadcasts: ["192.168.1.255", "192.168.1.42", "192.168.1.255", ""]
        )
        XCTAssertEqual(targets, ["192.168.1.42", "192.168.1.255"])
    }
}
