import SwiftUI
import XCTest
@testable import Starlight

private final class RecordingTransport: HostTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var paths: [String] = []

    var requestedPaths: [String] {
        lock.withLock { paths }
    }

    func send(_ request: HostHTTPRequest) async throws -> Data {
        lock.withLock { paths.append(request.url.path) }
        throw StreamError.hostOffline(hostName: "test")
    }
}

private final class Hook: @unchecked Sendable {
    var run: (@MainActor @Sendable () async -> Void)?
}

private final class HookTransport: HostTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var beforeFailing: (@MainActor @Sendable () async -> Void)?

    var sent: Int {
        lock.withLock { count }
    }

    func send(_ request: HostHTTPRequest) async throws -> Data {
        lock.withLock { count += 1 }
        await beforeFailing?()
        throw StreamError.hostOffline(hostName: "test")
    }
}

private final class ServerInfoTransport: HostTransport {
    func send(_ request: HostHTTPRequest) async throws -> Data {
        Data("<root status_code=\"200\"><hostname>LAN PC</hostname><appversion>7.1.431.-1</appversion><PairStatus>0</PairStatus></root>".utf8)
    }
}

private final class CountingStun: StunExternalAddressLookup, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var calls: Int {
        lock.withLock { count }
    }

    func findExternalIPv4(server: StunServerEndpoint, timeout: TimeInterval) async -> String? {
        lock.withLock { count += 1 }
        return nil
    }
}

@MainActor
final class DemoModeTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!
    private var identityStore: ClientIdentityStore!
    private var cloud: FakeCloudKeyValueBacking!
    private var transport: RecordingTransport!

    private let realHost = Host(name: "Real PC", address: "192.0.2.200", isPaired: true, state: .online)
    private let demoNames = ["Desk PC", "Living Room", "Studio Rig"]

    override func setUp() async throws {
        suite = "starlight.demo.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.demo.\(UUID().uuidString)")
        cloud = FakeCloudKeyValueBacking()
        transport = RecordingTransport()
        var settings = StreamSettings.default
        settings.iCloudSyncEnabled = true
        SettingsStore(defaults: defaults).saveSettings(settings)
        SettingsStore(defaults: defaults).saveHosts([realHost])
    }

    override func tearDown() async throws {
        identityStore.deleteAll()
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeModel() -> AppModel {
        AppModel(
            settingsStore: SettingsStore(defaults: defaults),
            identityStore: identityStore,
            transport: transport,
            cloudBacking: cloud
        )
    }

    private func stored() -> NSDictionary {
        NSDictionary(dictionary: defaults.persistentDomain(forName: suite) ?? [:])
    }

    func testTheDemoAddressTurnsOnDemoModeWithoutProbing() async throws {
        for address in ["demo", " Demo ", "DEMO\n"] {
            let model = makeModel()
            let added = try await model.addHost(address: address, httpPort: 47989, customName: "Mine")

            XCTAssertTrue(model.demoMode, address)
            XCTAssertTrue(model.demoStream, address)
            XCTAssertEqual(model.hosts.map(\.name), demoNames)
            XCTAssertEqual(added.name, "Desk PC")
            XCTAssertEqual(model.selectedHostID, added.id)
            XCTAssertTrue(added.isPaired)
            XCTAssertEqual(model.hosts.map(\.isPaired), [true, false, true])
            XCTAssertEqual(model.hosts.map(\.state), [.online, .online, .offline])
            XCTAssertEqual(model.appsByHostID.keys.map { $0 }, [added.id])
            XCTAssertEqual(model.appsByHostID[added.id]?.first?.title, "Veloren")
        }
        XCTAssertEqual(transport.requestedPaths, [])
    }

    func testOtherAddressesAreStillProbed() async throws {
        for address in ["demo.local", "demo2", "my-demo"] {
            let model = makeModel()
            let before = transport.requestedPaths.count
            _ = try await model.addHost(address: address, httpPort: 47989, customName: nil)

            XCTAssertFalse(model.demoMode, address)
            XCTAssertFalse(model.demoStream, address)
            XCTAssertGreaterThan(transport.requestedPaths.count, before, address)
        }
    }

    func testDemoModeSavesNothingSyncsNothingAndSendsNothing() async throws {
        let model = makeModel()
        let desk = try await model.addHost(address: "demo", httpPort: 47989, customName: nil)
        let living = model.hosts[1]
        let studio = model.hosts[2]
        let app = try XCTUnwrap(model.appsByHostID[desk.id]?[2])
        let before = stored()

        model.startCloudSync()
        model.syncWithCloud()
        var settings = model.settings
        settings.showStatsOverlay.toggle()
        model.updateSettings(settings)
        settings.iCloudSyncEnabled = false
        model.updateSettings(settings)
        settings.iCloudSyncEnabled = true
        model.updateSettings(settings)
        model.updateControlLayoutConfig(model.settings.controlLayoutConfig)
        model.updateDuoPosePreset(for: DuoPosePresetKey.allCases[0], wholeScreen: true)
        let insets = EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 70)
        model.recordStreamScene(StreamSceneMetrics(windowSize: CGSize(width: 951, height: 669), safeAreaInsets: insets, scale: 3))
        model.setAppHidden(true, appId: app.id, on: desk.id)
        model.renameHost(desk.id, to: "Renamed")
        await model.refreshAllHosts()
        await model.refreshHost(desk.id)
        await model.loadApps(for: desk)
        await model.loadBoxArtIfNeeded(host: desk, app: app)
        await model.wakeHost(studio)
        await model.runNetworkTest()
        await model.quitRunningApp(on: desk)
        _ = try await model.addHost(address: "192.0.2.77", httpPort: 47989, customName: nil)
        model.removeHost(living)
        await model.ensureCachedAppsLoadedForIntents()

        XCTAssertEqual(stored(), before)
        XCTAssertEqual(cloud.allKeys, [])
        XCTAssertEqual(cloud.synchronizeCalls, 0)
        XCTAssertEqual(transport.requestedPaths, [])
        XCTAssertEqual(model.clientUniqueIdPreview, "Demo")
        XCTAssertNil(identityStore.loadExistingUniqueId())
        XCTAssertEqual(model.networkTestResult?.outcome, .allPortsOpen)
        XCTAssertEqual(model.undiscoveredNearbyHosts(), [])
    }

    func testARelaunchReturnsToTheSavedHosts() async throws {
        let model = makeModel()
        _ = try await model.addHost(address: "demo", httpPort: 47989, customName: nil)
        model.renameHost(model.hosts[0].id, to: "Renamed")

        let relaunched = makeModel()
        XCTAssertFalse(relaunched.demoMode)
        XCTAssertEqual(relaunched.hosts.map(\.name), ["Real PC"])
    }

    func testRemovingEveryDemoHostStaysInDemoMode() async throws {
        let model = makeModel()
        _ = try await model.addHost(address: "demo", httpPort: 47989, customName: nil)
        let before = stored()

        for host in model.hosts {
            model.removeHost(host)
        }

        XCTAssertTrue(model.demoMode)
        XCTAssertTrue(model.demoStream)
        XCTAssertEqual(model.hosts, [])
        XCTAssertNil(model.selectedHostID)
        model.updateSettings(model.settings)
        model.updateControlLayoutConfig(model.settings.controlLayoutConfig)
        XCTAssertEqual(stored(), before)
        XCTAssertEqual(transport.requestedPaths, [])
    }

    func testTheDemoAddressDoesNothingWhileAStreamIsRunning() async throws {
        let model = makeModel()
        model.launchOrResume(host: realHost, app: StreamApp(id: 1, title: "Desktop"))
        XCTAssertNotNil(model.activeStream)
        let before = stored()

        do {
            _ = try await model.addHost(address: " Demo ", httpPort: 47989, customName: nil)
            XCTFail("demo was added over a running stream")
        } catch {
            XCTAssertEqual(error.localizedDescription, "End the stream to open the demo.")
        }

        XCTAssertFalse(model.demoMode)
        XCTAssertEqual(model.hosts.map(\.name), ["Real PC"])
        XCTAssertEqual(stored(), before)
        XCTAssertEqual(cloud.allKeys, [])
        XCTAssertEqual(transport.requestedPaths, [])
        XCTAssertNil(identityStore.loadExistingUniqueId())
    }

    func testAHostRefreshInFlightSendsNoFallbackOnceDemoIsOn() async throws {
        let transport = HookTransport()
        let model = AppModel(
            settingsStore: SettingsStore(defaults: defaults),
            identityStore: identityStore,
            transport: transport,
            cloudBacking: cloud
        )
        transport.beforeFailing = { _ = try? await model.addHost(address: "demo", httpPort: 47989, customName: nil) }
        let before = stored()

        await model.refreshHost(realHost.id)

        XCTAssertTrue(model.demoMode)
        XCTAssertEqual(transport.sent, 1)
        XCTAssertEqual(stored(), before)
    }

    func testAPathProbeInFlightStartsNoStunLookupOnceDemoIsOn() async throws {
        let stun = CountingStun()
        let hook = Hook()
        let model = AppModel(
            settingsStore: SettingsStore(defaults: defaults),
            identityStore: identityStore,
            transport: ServerInfoTransport(),
            stunLookup: stun,
            pathProbe: {
                await hook.run?()
                return StreamPathSnapshot(isVPN: false, isCellular: false, isWiFiOrWired: true, networkKey: "en0")
            },
            cloudBacking: cloud
        )
        let lan = Host(name: "LAN PC", address: "10.0.0.10")
        model.saveOrUpdateHost(lan)
        hook.run = { _ = try? await model.addHost(address: "demo", httpPort: 47989, customName: nil) }

        await model.refreshHost(lan.id)

        XCTAssertTrue(model.demoMode)
        XCTAssertEqual(stun.calls, 0)
    }

    func testAGameOnTheDemoHostStreamsAndQuitsWithoutAHost() async throws {
        let model = makeModel()
        let desk = try await model.addHost(address: "demo", httpPort: 47989, customName: nil)
        let other = try XCTUnwrap(model.appsByHostID[desk.id]?[2])

        model.launchOrResume(host: desk, app: other)
        XCTAssertEqual(model.pendingSwitch?.runningTitle, "Veloren")
        await model.confirmPendingSwitch()
        XCTAssertEqual(model.activeStream?.app, other)
        model.endActiveStream()

        XCTAssertNil(model.activeStream)
        XCTAssertNil(model.bannerError)
        XCTAssertEqual(transport.requestedPaths, [])
    }

    func testRestartingADemoStreamOnlyChangesItsSize() {
        let session = MoonlightSession()
        session.enterDemoStreaming(width: 1920, height: 1080)
        var settings = StreamSettings.default
        settings.resolution = .p720

        session.restart(settings: settings, nativeSize: CGSize(width: 2752, height: 2064), safeAreaSize: nil)

        XCTAssertEqual(session.state, .streaming)
        XCTAssertEqual(session.stats.width, 960)
        XCTAssertEqual(session.stats.height, 720)
    }
}
