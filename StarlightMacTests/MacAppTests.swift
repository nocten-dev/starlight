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

    func testRunningSessionStatusNamesTheApp() {
        let apps = [StreamApp(id: 101, title: "Steam"), StreamApp(id: 202, title: "Desktop")]
        let idle = Host(name: "Rig", address: "192.0.2.10", isPaired: true, currentGameId: 0, state: .online)
        let streaming = Host(name: "Rig", address: "192.0.2.10", isPaired: true, currentGameId: 101, state: .online)
        let unknownApp = Host(name: "Rig", address: "192.0.2.10", isPaired: true, currentGameId: 594305089, state: .online)

        XCTAssertEqual(MacRunningSessionPolicy.statusText(host: idle, apps: apps), "Online")
        XCTAssertEqual(MacRunningSessionPolicy.statusText(host: streaming, apps: apps), "Streaming Steam")
        XCTAssertEqual(MacRunningSessionPolicy.statusText(host: unknownApp, apps: apps), "Busy")
        XCTAssertEqual(MacRunningSessionPolicy.statusText(host: streaming, apps: []), "Busy")
    }

    func testLaunchWhileAnotherAppRunsAsksFirst() {
        let apps = [StreamApp(id: 101, title: "Steam"), StreamApp(id: 202, title: "Desktop")]
        let idle = Host(name: "Rig", address: "192.0.2.10", isPaired: true, currentGameId: 0, state: .online)
        let streaming = Host(name: "Rig", address: "192.0.2.10", isPaired: true, currentGameId: 101, state: .online)
        let unknownApp = Host(name: "Rig", address: "192.0.2.10", isPaired: true, currentGameId: 9, state: .online)

        XCTAssertEqual(MacRunningSessionPolicy.decision(host: idle, app: apps[1], apps: apps), .launch)
        XCTAssertEqual(MacRunningSessionPolicy.decision(host: streaming, app: apps[0], apps: apps), .resume)
        XCTAssertEqual(MacRunningSessionPolicy.decision(host: streaming, app: apps[1], apps: apps), .switchApps(runningTitle: "Steam"))
        XCTAssertEqual(MacRunningSessionPolicy.decision(host: unknownApp, app: apps[1], apps: apps), .switchApps(runningTitle: "the running app"))
    }

    func testFailedLaunchIsBlamedOnRunningSessionOnlyWhenHostIsBusy() {
        let busy = Host(name: "Rig", address: "192.0.2.10", isPaired: true, currentGameId: 101, state: .online)
        let idle = Host(name: "Rig", address: "192.0.2.10", isPaired: true, currentGameId: 0, state: .online)
        let rejected = StreamError.serverError(code: 503, message: "Failed to start session")

        // the host's rejection counts for a launch and for a resume of the stuck app alike
        XCTAssertTrue(MacRunningSessionPolicy.isBlockedByRunningSession(error: rejected, host: busy))
        XCTAssertFalse(MacRunningSessionPolicy.isBlockedByRunningSession(error: rejected, host: idle))
        XCTAssertFalse(MacRunningSessionPolicy.isBlockedByRunningSession(error: nil, host: busy))
        // a stream that started and then failed is not blamed on a running session
        XCTAssertFalse(MacRunningSessionPolicy.isBlockedByRunningSession(error: .streamEnded(reason: nil), host: busy))
        XCTAssertFalse(MacRunningSessionPolicy.isBlockedByRunningSession(error: .portsBlocked(detail: nil), host: busy))
    }

    func testLibraryGridColumnsScaleWithWidth() {
        XCTAssertEqual(MacLibraryGridMetrics.columnCount(forWidth: 320), 2)
        XCTAssertEqual(MacLibraryGridMetrics.columnCount(forWidth: 700), 4)
        XCTAssertEqual(MacLibraryGridMetrics.columnCount(forWidth: 1050), 6)
        XCTAssertEqual(MacLibraryGridMetrics.columnCount(forWidth: 2000), 8)
    }

    func testDisplayCapabilitiesReportHDRHeadroomAndClampFPS() {
        let sdr60 = MacDisplayCapabilities.from(edrHeadroom: 1.0, maxFPS: 60)
        XCTAssertFalse(sdr60.supportsHDR)
        XCTAssertEqual(sdr60.maxFPS, 60)

        let xdr120 = MacDisplayCapabilities.from(edrHeadroom: 1.6, maxFPS: 120)
        XCTAssertTrue(xdr120.supportsHDR)
        XCTAssertEqual(xdr120.maxFPS, 120)

        let lowFps = MacDisplayCapabilities.from(edrHeadroom: 0.9, maxFPS: 0)
        XCTAssertFalse(lowFps.supportsHDR)
        XCTAssertEqual(lowFps.maxFPS, 60)
    }

    func testStreamVideoFrameFitsAspectInWideAndTallWindows() {
        let wide = MacStreamVideoFrame.fittedRect(in: CGSize(width: 1600, height: 600), videoAspect: 16.0 / 9.0)
        XCTAssertEqual(wide.height, 600, accuracy: 0.5)
        XCTAssertEqual(wide.width, 600 * (16.0 / 9.0), accuracy: 0.5)
        XCTAssertEqual(wide.midX, 800, accuracy: 0.5)

        let tall = MacStreamVideoFrame.fittedRect(in: CGSize(width: 760, height: 900), videoAspect: 16.0 / 9.0)
        XCTAssertEqual(tall.width, 760, accuracy: 0.5)
        XCTAssertEqual(tall.height, 760 / (16.0 / 9.0), accuracy: 0.5)
        XCTAssertEqual(tall.midY, 450, accuracy: 0.5)

        XCTAssertEqual(MacStreamVideoFrame.fittedRect(in: .zero, videoAspect: 16.0 / 9.0), .zero)
    }

    @MainActor
    func testSampleBufferHostViewUsesAspectFitDisplayLayer() {
        let view = MacSampleBufferHostView(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
        XCTAssertEqual(view.displayLayer.videoGravity, .resizeAspect)
    }

    @MainActor
    func testActivityGuardAndCommandBridgeLifecycle() {
        let guardToken = MacStreamActivityGuard()
        XCTAssertFalse(guardToken.isActive)
        guardToken.begin(reason: "Unit test")
        XCTAssertTrue(guardToken.isActive)
        guardToken.end()
        XCTAssertFalse(guardToken.isActive)
        guardToken.end()
        XCTAssertFalse(guardToken.isActive)

        let bridge = MacStreamCommandBridge()
        var toggled = false
        bridge.isStreaming = true
        bridge.onToggleFullScreen = { toggled = true }
        bridge.onToggleFullScreen?()
        XCTAssertTrue(toggled)
        bridge.reset()
        XCTAssertFalse(bridge.isStreaming)
        XCTAssertNil(bridge.onToggleFullScreen)
    }
}
