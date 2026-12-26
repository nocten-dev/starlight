import Foundation
import XCTest
@testable import StarlightCore

private typealias Host = StarlightCore.Host

private final class RunningStateHostTransport: HostTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var runningID: Int
    private var _serverInfoCount = 0

    var serverInfoCount: Int {
        lock.withLock { _serverInfoCount }
    }

    init(running: Int) {
        self.runningID = running
    }

    func send(_ request: HostHTTPRequest) async throws -> Data {
        let current = lock.withLock { runningID }
        if request.url.path.contains("applist") {
            return Data("""
            <root status_code="200">
              <App><ID>101</ID><AppTitle>Steam</AppTitle><IsHdrSupported>1</IsHdrSupported></App>
              <App><ID>103</ID><AppTitle>Hades II</AppTitle><IsHdrSupported>0</IsHdrSupported></App>
            </root>
            """.utf8)
        }
        lock.withLock { _serverInfoCount += 1 }
        return Data("""
        <root status_code="200">
          <hostname>Desk PC</hostname>
          <appversion>7.1.431.-1</appversion>
          <GfeVersion>3.23.0.74</GfeVersion>
          <uniqueid>UID-DESK-1</uniqueid>
          <HttpsPort>47984</HttpsPort>
          <PairStatus>1</PairStatus>
          <currentgame>\(current)</currentgame>
          <state>SUNSHINE_SERVER_FREE</state>
        </root>
        """.utf8)
    }
}

final class RunningSessionStateTests: XCTestCase {
    private let hades = StreamApp(id: 103, title: "Hades II")

    @MainActor
    private func makeModel(running: Int, transport: RunningStateHostTransport) throws -> (AppModel, Host, String) {
        let suite = "starlight.core.running.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let store = SettingsStore(defaults: defaults)
        let host = Host(
            name: "Desk PC",
            address: "10.0.0.10",
            serverCertPEM: "-----BEGIN CERTIFICATE-----\nTEST\n-----END CERTIFICATE-----",
            isPaired: true,
            currentGameId: running,
            state: .online
        )
        store.saveHosts([host])
        let identity = ClientIdentityStore(ephemeral: try ClientIdentityStore.generateEphemeral())
        let model = AppModel(
            settingsStore: store,
            identityStore: identity,
            transport: transport
        )
        return (model, host, suite)
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @MainActor
    func testStartingMarksTheAppRunningRightAway() throws {
        let (model, host, suite) = try makeModel(running: 0, transport: RunningStateHostTransport(running: 0))
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        model.launchOrResume(host: host, app: hades)
        XCTAssertEqual(model.hosts[0].currentGameId, 103)
    }

    @MainActor
    func testARefusedStartIsCorrectedByAskingTheHost() async throws {
        let transport = RunningStateHostTransport(running: 0)
        let (model, host, suite) = try makeModel(running: 0, transport: transport)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        model.launchOrResume(host: host, app: hades)
        let context = try XCTUnwrap(model.activeStream)
        let asked = transport.serverInfoCount

        model.clearEndedStream(id: context.id)
        await waitUntil { transport.serverInfoCount > asked && model.hosts[0].currentGameId == 0 }
        XCTAssertGreaterThan(transport.serverInfoCount, asked)
        XCTAssertEqual(model.hosts[0].currentGameId, 0)
    }

    @MainActor
    func testLeavingAStreamKeepsTheAppTheHostStillRuns() async throws {
        let transport = RunningStateHostTransport(running: 103)
        let (model, host, suite) = try makeModel(running: 0, transport: transport)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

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
}
