import XCTest
@testable import Starlight

/// A host that holds one running app until /cancel, like Sunshine and Moonshine.
private final class BusyHostTransport: HostTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var runningID: Int
    private(set) var cancelCount = 0
    private(set) var serverInfoCount = 0
    var cancelFails = false
    var cancelKeepsRunning = false

    init(running: Int) {
        runningID = running
    }

    var running: Int {
        lock.withLock { runningID }
    }

    func send(_ request: HostHTTPRequest) async throws -> Data {
        switch request.url.path {
        case "/cancel":
            if cancelFails { throw StreamError.hostOffline(hostName: "Desk PC") }
            lock.withLock {
                cancelCount += 1
                if !cancelKeepsRunning { runningID = 0 }
            }
            return Data("<root status_code=\"200\"><cancel>1</cancel></root>".utf8)
        case "/applist":
            return Data("""
            <root status_code="200">
              <App><AppTitle>Steam Big Picture</AppTitle><ID>101</ID></App>
              <App><AppTitle>Hades II</AppTitle><ID>103</ID></App>
            </root>
            """.utf8)
        default:
            lock.withLock { serverInfoCount += 1 }
            return Data("""
            <root status_code="200">
              <hostname>Desk PC</hostname>
              <appversion>7.1.431.-1</appversion>
              <uniqueid>HOSTUNIQUE000001</uniqueid>
              <HttpsPort>47984</HttpsPort>
              <PairStatus>1</PairStatus>
              <currentgame>\(running)</currentgame>
            </root>
            """.utf8)
        }
    }
}

@MainActor
final class RunningSessionSwitchTests: XCTestCase {
    private let steam = StreamApp(id: 101, title: "Steam Big Picture")
    private let hades = StreamApp(id: 103, title: "Hades II")

    private func makeModel(running: Int, transport: BusyHostTransport) throws -> (AppModel, Host) {
        let suite = "com.patrickhere.starlight.switch.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }

        let identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.switch.\(UUID().uuidString)")
        addTeardownBlock { identityStore.deleteAll() }

        let cert = try ClientIdentityStore.generateEphemeral(uniqueId: "SERVER0000000055")
        let host = Host(
            name: "Desk PC",
            address: "192.0.2.70",
            uniqueId: "HOSTUNIQUE000001",
            serverCertPEM: cert.certificatePEM,
            appVersion: "7.1.431.-1",
            isPaired: true,
            currentGameId: running,
            state: .online
        )
        let store = SettingsStore(defaults: defaults)
        store.saveHosts([host])
        let model = AppModel(settingsStore: store, identityStore: identityStore, transport: transport)
        model.appsByHostID[host.id] = [steam, hades]
        return (model, host)
    }

    private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func testLaunchesStraightAwayWhenNothingRuns() throws {
        let (model, host) = try makeModel(running: 0, transport: BusyHostTransport(running: 0))
        model.launchOrResume(host: host, app: hades)
        XCTAssertEqual(model.activeStream?.app, hades)
        XCTAssertEqual(model.activeStream?.isResume, false)
        XCTAssertNil(model.pendingSwitch)
    }

    func testResumesTheRunningApp() throws {
        let (model, host) = try makeModel(running: 101, transport: BusyHostTransport(running: 101))
        model.launchOrResume(host: model.hosts[0], app: steam)
        XCTAssertEqual(model.activeStream?.app, steam)
        XCTAssertEqual(model.activeStream?.isResume, true)
        XCTAssertNil(model.pendingSwitch)
        XCTAssertEqual(host.currentGameId, 101)
    }

    func testAnotherAppWaitsForConfirmationAndStartsNothing() throws {
        let (model, _) = try makeModel(running: 101, transport: BusyHostTransport(running: 101))
        model.launchOrResume(host: model.hosts[0], app: hades)
        XCTAssertNil(model.activeStream)
        let pending = try XCTUnwrap(model.pendingSwitch)
        XCTAssertEqual(pending.app, hades)
        XCTAssertEqual(pending.runningTitle, "Steam Big Picture")
    }

    func testAnUnknownRunningAppIsCalledAnotherApp() throws {
        let (model, _) = try makeModel(running: 594305089, transport: BusyHostTransport(running: 594305089))
        model.launchOrResume(host: model.hosts[0], app: hades)
        XCTAssertEqual(model.pendingSwitch?.runningTitle, "another app")
    }

    func testAnUnpairedHostNeverAsksToSwitch() throws {
        let (model, _) = try makeModel(running: 101, transport: BusyHostTransport(running: 101))
        var unpaired = model.hosts[0]
        unpaired.isPaired = false
        model.launchOrResume(host: unpaired, app: hades)
        XCTAssertNil(model.pendingSwitch)
        XCTAssertNil(model.activeStream)
        XCTAssertEqual(model.bannerError, .notPaired(hostName: "Desk PC"))
    }

    func testConfirmingQuitsTheRunningAppThenLaunchesTheNewOne() async throws {
        let transport = BusyHostTransport(running: 101)
        let (model, _) = try makeModel(running: 101, transport: transport)
        model.launchOrResume(host: model.hosts[0], app: hades)

        await model.confirmPendingSwitch()

        XCTAssertEqual(transport.cancelCount, 1)
        XCTAssertNil(model.pendingSwitch)
        XCTAssertEqual(model.activeStream?.app, hades)
        XCTAssertEqual(model.activeStream?.isResume, false)
        XCTAssertEqual(model.activeStream?.host.currentGameId, 0)
    }

    func testAFailedQuitStartsNothingAndSaysWhy() async throws {
        let transport = BusyHostTransport(running: 101)
        transport.cancelFails = true
        let (model, _) = try makeModel(running: 101, transport: transport)
        model.launchOrResume(host: model.hosts[0], app: hades)

        await model.confirmPendingSwitch()

        XCTAssertNil(model.activeStream)
        XCTAssertNil(model.pendingSwitch)
        XCTAssertNotNil(model.bannerError)
        XCTAssertNil(model.statusNotice)
    }

    func testAHostThatStaysBusyAfterAGoodQuitSaysSo() async throws {
        let transport = BusyHostTransport(running: 101)
        transport.cancelKeepsRunning = true
        let (model, _) = try makeModel(running: 101, transport: transport)
        model.launchOrResume(host: model.hosts[0], app: hades)

        await model.confirmPendingSwitch()

        XCTAssertEqual(transport.cancelCount, 1)
        XCTAssertNil(model.activeStream)
        XCTAssertNil(model.pendingSwitch)
        XCTAssertNil(model.bannerError)
        XCTAssertEqual(model.statusNotice, "Desk PC still has an app running. Try again in a moment.")
    }

    func testStartingMarksTheAppRunningRightAway() throws {
        let (model, host) = try makeModel(running: 0, transport: BusyHostTransport(running: 0))
        model.launchOrResume(host: host, app: hades)
        XCTAssertEqual(model.hosts[0].currentGameId, 103)
    }

    func testARefusedStartIsCorrectedByAskingTheHost() async throws {
        let transport = BusyHostTransport(running: 0)
        let (model, host) = try makeModel(running: 0, transport: transport)
        model.launchOrResume(host: host, app: hades)
        let context = try XCTUnwrap(model.activeStream)
        let asked = transport.serverInfoCount

        model.clearEndedStream(id: context.id)
        await waitUntil { transport.serverInfoCount > asked && model.hosts[0].currentGameId == 0 }
        XCTAssertGreaterThan(transport.serverInfoCount, asked)
        XCTAssertEqual(model.hosts[0].currentGameId, 0)
    }

    func testLeavingAStreamKeepsTheAppTheHostStillRuns() async throws {
        let transport = BusyHostTransport(running: 103)
        let (model, host) = try makeModel(running: 0, transport: transport)
        model.launchOrResume(host: host, app: hades)
        let asked = transport.serverInfoCount

        model.endActiveStream()
        await waitUntil { transport.serverInfoCount > asked }
        XCTAssertGreaterThan(transport.serverInfoCount, asked)
        XCTAssertNil(model.activeStream)
        XCTAssertEqual(model.hosts[0].currentGameId, 103)

        model.launchOrResume(host: model.hosts[0], app: hades)
        XCTAssertEqual(model.activeStream?.isResume, true)
    }

    func testCancellingTheDialogKeepsTheRunningApp() throws {
        let transport = BusyHostTransport(running: 101)
        let (model, _) = try makeModel(running: 101, transport: transport)
        model.launchOrResume(host: model.hosts[0], app: hades)
        model.pendingSwitch = nil
        XCTAssertNil(model.activeStream)
        XCTAssertEqual(transport.cancelCount, 0)
        XCTAssertEqual(transport.running, 101)
    }
}
