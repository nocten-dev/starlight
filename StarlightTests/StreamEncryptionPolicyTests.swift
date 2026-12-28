import XCTest
@testable import Starlight

final class StreamEncryptionPolicyTests: XCTestCase {
    private func flags(_ address: String, _ network: StreamNetworkProfile = .lan) -> Int32 {
        StreamEncryptionPolicy.flags(network: network, hostAddress: address)
    }

    func testAudioIsAlwaysEncrypted() {
        for address in ["192.168.1.20", "203.0.113.9", "pc.example.com"] {
            XCTAssertNotEqual(flags(address) & Int32(ENCFLG_AUDIO), 0, address)
        }
        XCTAssertNotEqual(flags("10.0.0.2", .tunnel) & Int32(ENCFLG_AUDIO), 0)
    }

    func testLocalStreamsKeepVideoUnencrypted() {
        for address in ["10.0.0.52", "172.16.4.2", "172.31.255.1", "192.168.0.10", "169.254.3.4", "127.0.0.1",
                        "fe80::1", "fd12:3456::1", "gamingpc.local", "gamingpc", "pc.home.arpa"] {
            XCTAssertEqual(flags(address), StreamEncryptionPolicy.audioOnly, address)
            XCTAssertEqual(flags(address) & Int32(ENCFLG_VIDEO), 0, address)
        }
    }

    func testAPublicHostGetsVideoEncrypted() {
        for address in ["203.0.113.9", "8.8.8.8", "172.32.0.1", "pc.example.com", "2001:db8::1"] {
            XCTAssertEqual(flags(address), StreamEncryptionPolicy.audioAndVideo, address)
        }
    }

    func testATunnelEncryptsEvenToAPrivateAddress() {
        XCTAssertEqual(flags("10.0.0.52", .tunnel), StreamEncryptionPolicy.audioAndVideo)
    }

    func testTheCarrierGradeNatRangeCountsAsRemote() {
        // tailscale and carrier nat live in 100.64.0.0/10, which is not a lan
        XCTAssertEqual(flags("100.101.102.103"), StreamEncryptionPolicy.audioAndVideo)
    }

    func testTheFlagValuesAreTheLibraryOnes() {
        XCTAssertEqual(StreamEncryptionPolicy.audioOnly, 0x1)
        XCTAssertEqual(StreamEncryptionPolicy.audioAndVideo, 0x3)
    }
}
