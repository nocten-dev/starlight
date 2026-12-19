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
}
