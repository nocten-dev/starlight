import XCTest
@testable import Starlight

final class HostRailPolicyTests: XCTestCase {
    func testHostListRailIsContextualAndNeverGreyedOut() {
        XCTAssertEqual(
            HostRailPolicy.hostListTrailingItems(hostCount: 0, isRefreshing: false),
            [.addHost]
        )
        XCTAssertEqual(
            HostRailPolicy.hostListTrailingItems(hostCount: 2, isRefreshing: false),
            [.refresh, .addHost]
        )
        XCTAssertEqual(
            HostRailPolicy.hostListTrailingItems(hostCount: 2, isRefreshing: true),
            [.addHost]
        )
    }

    func testHostDetailRailShowsWakeOnlyWhenOfflineWithMAC() {
        let offlineWithMAC = Host(
            name: "Studio Rig",
            address: "192.0.2.42",
            macAddress: "AA:BB:CC:DD:EE:03",
            isPaired: true,
            state: .offline
        )
        let offlineNoMAC = Host(
            name: "Studio Rig",
            address: "192.0.2.42",
            macAddress: nil,
            isPaired: true,
            state: .offline
        )
        let onlineWithMAC = Host(
            name: "Studio Rig",
            address: "192.0.2.42",
            macAddress: "AA:BB:CC:DD:EE:03",
            isPaired: true,
            state: .online
        )

        XCTAssertEqual(
            HostRailPolicy.hostDetailItems(
                for: offlineWithMAC,
                hiddenAppCount: 0,
                showingHiddenApps: false,
                isRefreshing: false
            ),
            [.wakePC, .refresh, .renameHost]
        )
        XCTAssertEqual(
            HostRailPolicy.hostDetailItems(
                for: offlineNoMAC,
                hiddenAppCount: 0,
                showingHiddenApps: false,
                isRefreshing: false
            ),
            [.refresh, .renameHost]
        )
        XCTAssertEqual(
            HostRailPolicy.hostDetailItems(
                for: onlineWithMAC,
                hiddenAppCount: 0,
                showingHiddenApps: false,
                isRefreshing: false
            ),
            [.refresh, .renameHost]
        )
    }

    func testHostDetailRailShowsResumeAndQuitOnlyWhenAppRunning() {
        let running = Host(
            name: "Desk PC",
            address: "192.0.2.10",
            isPaired: true,
            currentGameId: 101,
            state: .online
        )
        let items = HostRailPolicy.hostDetailItems(
            for: running,
            hiddenAppCount: 0,
            showingHiddenApps: false,
            isRefreshing: false
        )
        XCTAssertEqual(items, [.resumeApp, .quitApp, .refresh, .renameHost])
        XCTAssertLessThanOrEqual(items.count, HostRailPolicy.maxButtons)
    }

    func testHostDetailRailCapsAtFiveButtonsWithRunningAppAndHiddenApps() {
        let running = Host(
            name: "Desk PC",
            address: "192.0.2.10",
            isPaired: true,
            currentGameId: 101,
            state: .online
        )
        let items = HostRailPolicy.hostDetailItems(
            for: running,
            hiddenAppCount: 2,
            showingHiddenApps: false,
            isRefreshing: false
        )
        XCTAssertEqual(items, [.resumeApp, .quitApp, .toggleHiddenApps, .refresh, .renameHost])
        XCTAssertEqual(items.count, 5)
    }

    func testHostDetailRailUnpairedShowsPairHostAndHidesPairedActions() {
        let unpaired = Host(
            name: "Living Room",
            address: "192.0.2.24",
            isPaired: false,
            currentGameId: 101,
            state: .online
        )
        let items = HostRailPolicy.hostDetailItems(
            for: unpaired,
            hiddenAppCount: 3,
            showingHiddenApps: false,
            isRefreshing: false
        )
        XCTAssertEqual(items, [.pairHost, .refresh, .renameHost])
    }
}
