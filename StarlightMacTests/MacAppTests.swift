import StarlightCore
import XCTest
@testable import Starlight

final class MacAppTests: XCTestCase {
    func testHostMenuPolicyMatchesHostState() {
        let offlineWithMac = Host(name: "Rig", address: "192.0.2.10", macAddress: "AA:BB:CC:DD:EE:01", isPaired: true, state: .offline)
        let offlineNoMac = Host(name: "Rig", address: "192.0.2.10", isPaired: true, state: .offline)
        let unpairedOnline = Host(name: "Living Room", address: "192.0.2.20", isPaired: false, state: .online)
        let runningOnline = Host(name: "Desk", address: "192.0.2.30", isPaired: true, currentGameId: 101, state: .online)

        XCTAssertFalse(MacHostMenuPolicy.canWake(nil))
        XCTAssertTrue(MacHostMenuPolicy.canWake(offlineWithMac))
        XCTAssertFalse(MacHostMenuPolicy.canWake(offlineNoMac))
        XCTAssertFalse(MacHostMenuPolicy.canWake(runningOnline))

        XCTAssertTrue(MacHostMenuPolicy.canPair(unpairedOnline))
        XCTAssertFalse(MacHostMenuPolicy.canPair(runningOnline))

        XCTAssertTrue(MacHostMenuPolicy.canQuitRunningApp(runningOnline))
        XCTAssertFalse(MacHostMenuPolicy.canQuitRunningApp(unpairedOnline))
        XCTAssertFalse(MacHostMenuPolicy.canQuitRunningApp(offlineWithMac))
    }

    func testLibraryGridColumnsScaleWithWidth() {
        XCTAssertEqual(MacLibraryGridMetrics.columnCount(forWidth: 320), 2)
        XCTAssertEqual(MacLibraryGridMetrics.columnCount(forWidth: 700), 4)
        XCTAssertEqual(MacLibraryGridMetrics.columnCount(forWidth: 1050), 6)
        XCTAssertEqual(MacLibraryGridMetrics.columnCount(forWidth: 2000), 8)
    }
}
