import XCTest
@testable import Starlight

final class HostAddressTests: XCTestCase {
    private func host(_ address: String, port: Int = 47989, uniqueId: String? = nil, alternates: [HostAddress] = []) -> Host {
        Host(name: "Gaming Rig", address: address, httpPort: port, uniqueId: uniqueId, alternateAddresses: alternates)
    }

    func testPrivateAndLocalNamesCountAsLAN() {
        for address in ["10.0.0.10", "192.168.1.5", "172.16.0.2", "172.31.255.1", "169.254.3.4", "rig.local", "rig", "fd00::1", "fe80::1"] {
            XCTAssertTrue(HostAddress(address: address, port: 47989).isLocal, address)
        }
    }

    func testPublicAddressesAndNamesAreNotLAN() {
        for address in ["136.49.196.122", "wg.example.dev", "172.32.0.1", "8.8.8.8", "2001:db8::1"] {
            XCTAssertFalse(HostAddress(address: address, port: 47989).isLocal, address)
        }
    }

    func testEndpointsTryTheLANAddressFirstWhateverOrderTheyWereAdded() {
        let rig = host("wg.example.dev", alternates: [HostAddress(address: "10.0.0.10", port: 47989), HostAddress(address: "203.0.113.9", port: 47989)])
        XCTAssertEqual(rig.endpoints.map(\.address), ["10.0.0.10", "wg.example.dev", "203.0.113.9"])
    }

    func testEndpointsDropDuplicatesIgnoringCase() {
        let rig = host("Rig.Example.Dev", alternates: [HostAddress(address: "rig.example.dev", port: 47989)])
        XCTAssertEqual(rig.endpoints.count, 1)
    }

    func testSamePortOnADifferentAddressIsADistinctEndpoint() {
        var rig = host("10.0.0.10")
        rig.addAlternate(HostAddress(address: "10.0.0.10", port: 50000))
        rig.addAlternate(HostAddress(address: "10.0.0.10", port: 47989))
        XCTAssertEqual(rig.endpoints.map(\.port), [47989, 50000])
    }

    func testUsingAnEndpointSwapsTheAddressAndDropsTheFallbackList() {
        let rig = host("10.0.0.10", alternates: [HostAddress(address: "wg.example.dev", port: 51000)])
        let swapped = rig.using(HostAddress(address: "wg.example.dev", port: 51000))
        XCTAssertEqual(swapped.address, "wg.example.dev")
        XCTAssertEqual(swapped.httpPort, 51000)
        XCTAssertTrue(swapped.alternateAddresses.isEmpty)
        XCTAssertEqual(swapped.id, rig.id)
    }

    func testSavedHostsFromBeforeAlternateAddressesStillDecode() throws {
        let old = Host(name: "Old", address: "10.0.0.2")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        json.removeValue(forKey: "alternateAddresses")
        let decoded = try JSONDecoder().decode(Host.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded.alternateAddresses, [])
        XCTAssertEqual(decoded.address, "10.0.0.2")
    }

    func testAddressesSurviveEncodeAndDecode() throws {
        let rig = host("10.0.0.10", alternates: [HostAddress(address: "wg.example.dev", port: 47989)])
        let back = try JSONDecoder().decode(Host.self, from: JSONEncoder().encode(rig))
        XCTAssertEqual(back.alternateAddresses, rig.alternateAddresses)
    }

    func testAddingTheHostnameOfAKnownHostByUniqueIdAddsAnAddressInsteadOfASecondHost() {
        var existing = host("10.0.0.10", uniqueId: "RIG0000000000001")
        existing.isPaired = true
        existing.serverCertPEM = "PEM"
        let incoming = host("wg.example.dev", uniqueId: "rig0000000000001")

        XCTAssertTrue(AppModel.isSameHost(existing, incoming))
        let merged = AppModel.mergeSameHost(existing: existing, incoming: incoming)

        XCTAssertEqual(merged.id, existing.id)
        XCTAssertEqual(merged.address, "10.0.0.10")
        XCTAssertEqual(merged.alternateAddresses, [HostAddress(address: "wg.example.dev", port: 47989)])
        XCTAssertTrue(merged.isPaired)
        XCTAssertEqual(merged.serverCertPEM, "PEM")
    }

    func testMergingTheSameAddressTwiceKeepsTheFallbacksAndAddsNothing() {
        let existing = host("10.0.0.10", uniqueId: "RIG1", alternates: [HostAddress(address: "wg.example.dev", port: 47989)])
        let merged = AppModel.mergeSameHost(existing: existing, incoming: host("10.0.0.10", uniqueId: "RIG1"))
        XCTAssertEqual(merged.alternateAddresses, existing.alternateAddresses)
    }

    func testHostsWithDifferentUniqueIdsStaySeparateEvenOnTheSameAddress() {
        XCTAssertFalse(AppModel.isSameHost(host("10.0.0.10", uniqueId: "A"), host("10.0.0.10", uniqueId: "B")))
    }

    func testWithoutAUniqueIdHostsMatchByAnyKnownAddress() {
        let existing = host("10.0.0.10", alternates: [HostAddress(address: "wg.example.dev", port: 47989)])
        XCTAssertTrue(AppModel.isSameHost(existing, host("wg.example.dev")))
        XCTAssertFalse(AppModel.isSameHost(existing, host("10.0.0.11")))
    }

    func testServerInfoExternalAddressIsParsed() throws {
        let xml = """
        <root status_code="200"><hostname>Rig</hostname><appversion>7.1.431.-1</appversion><uniqueid>R1</uniqueid>\
        <HttpsPort>47984</HttpsPort><ExternalPort>47989</ExternalPort><ExternalIP>203.0.113.9</ExternalIP></root>
        """
        let info = try HostXMLParser.parseServerInfo(Data(xml.utf8))
        XCTAssertEqual(info.externalAddress, "203.0.113.9")
        XCTAssertEqual(info.externalPort, 47989)
    }

    func testEndpointsOrderLocalThenManualThenAutomaticExternalAddress() {
        let rig = Host(
            name: "Gaming Rig",
            address: "10.0.0.10",
            alternateAddresses: [HostAddress(address: "wg.example.dev", port: 47989)],
            externalAddress: HostAddress(address: "203.0.113.20", port: 47989)
        )
        XCTAssertEqual(rig.endpoints.map(\.address), ["10.0.0.10", "wg.example.dev", "203.0.113.20"])

        let lanWithAuto = Host(
            name: "Gaming Rig",
            address: "10.0.0.10",
            externalAddress: HostAddress(address: "203.0.113.20", port: 47989)
        )
        XCTAssertEqual(lanWithAuto.endpoints.map(\.address), ["10.0.0.10", "203.0.113.20"])
        XCTAssertEqual(lanWithAuto.resolvedExternalAddress?.source, .automatic)
        XCTAssertEqual(lanWithAuto.resolvedExternalAddress?.detailLine, "External: 203.0.113.20 (found automatically)")

        XCTAssertEqual(rig.resolvedExternalAddress?.source, .manual)
        XCTAssertEqual(rig.resolvedExternalAddress?.detailLine, "External: wg.example.dev (manual)")

        let swapped = lanWithAuto.using(HostAddress(address: "203.0.113.20", port: 47989))
        XCTAssertEqual(swapped.endpoints.map(\.address), ["203.0.113.20"])
        XCTAssertNil(swapped.externalAddress)
    }

    func testAddingSameAddressManuallyPromotesAutomaticExternalToManual() {
        var rig = Host(
            name: "Gaming Rig",
            address: "10.0.0.10",
            externalAddress: HostAddress(address: "203.0.113.25", port: 47989)
        )
        rig.addAlternate(HostAddress(address: "203.0.113.25", port: 47989))
        XCTAssertEqual(rig.resolvedExternalAddress?.source, .manual)
        XCTAssertEqual(rig.endpoints.map(\.address), ["10.0.0.10", "203.0.113.25"])
    }
}
