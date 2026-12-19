import XCTest
@testable import Starlight

final class StreamErrorMappingTests: XCTestCase {
    func testPairingNeverSurfacesTheLaunchTimeNotPairedText() {
        let mapped = PairingService.pairingError(from: StreamError.notPaired(hostName: "Gaming Rig"), hostName: "Gaming Rig")
        XCTAssertFalse(mapped.localizedDescription.contains("Pair the host first"))
        XCTAssertTrue(mapped.localizedDescription.contains("Gaming Rig"))
        XCTAssertEqual(
            PairingService.pairingError(from: StreamError.hostOffline(hostName: "Gaming Rig"), hostName: "Gaming Rig") as? StreamError,
            .hostOffline(hostName: "Gaming Rig")
        )
    }
}
