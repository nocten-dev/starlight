import XCTest
@testable import Starlight

final class SettingsStoreTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "com.patrickhere.starlight.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testDefaultSettingsWhenEmpty() {
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.loadSettings(), .default)
    }

    func testSettingsSaveLoadAndClamping() {
        let store = SettingsStore(defaults: defaults)
        let custom = StreamSettings(
            resolution: .custom,
            customWidth: 2561,
            customHeight: 1441,
            fps: .fps120,
            bitrateKbps: 999_000,
            codec: .av1,
            enableHDR: true,
            framePacing: .smoothest,
            videoScaling: .fit,
            touchMode: .direct,
            onScreenControls: .full,
            multiController: false,
            swapABXYButtons: true,
            optimizeGameSettings: false,
            playAudioOnPC: true,
            audioChannels: .surround71,
            showStatsOverlay: true
        )
        store.saveSettings(custom)

        let loaded = store.loadSettings()
        XCTAssertEqual(loaded.resolution, .custom)
        XCTAssertEqual(loaded.customWidth, 2560)
        XCTAssertEqual(loaded.customHeight, 1440)
        XCTAssertEqual(loaded.fps, .fps120)
        XCTAssertEqual(loaded.bitrateKbps, StreamSettings.maxBitrateKbps)
        XCTAssertEqual(loaded.codec, .av1)
        XCTAssertTrue(loaded.enableHDR)
        XCTAssertEqual(loaded.framePacing, .smoothest)
        XCTAssertEqual(loaded.videoScaling, .fit)
        XCTAssertEqual(loaded.touchMode, .direct)
        XCTAssertEqual(loaded.onScreenControls, .full)
        XCTAssertFalse(loaded.multiController)
        XCTAssertTrue(loaded.swapABXYButtons)
        XCTAssertFalse(loaded.optimizeGameSettings)
        XCTAssertTrue(loaded.playAudioOnPC)
        XCTAssertEqual(loaded.audioChannels, .surround71)
        XCTAssertTrue(loaded.showStatsOverlay)
    }

    func testNativeAndSafeAreaResolutionsRoundToEvenLandscapeDimensions() {
        let full = ResolutionPreset.fullNative.dimensions(nativeSize: CGSize(width: 1179, height: 2556))
        XCTAssertEqual(full.width, 2556)
        XCTAssertEqual(full.height, 1178)
        XCTAssertEqual(full.width % 2, 0)
        XCTAssertEqual(full.height % 2, 0)

        let safe = ResolutionPreset.safeArea.dimensions(
            nativeSize: CGSize(width: 1179, height: 2556),
            safeAreaSize: CGSize(width: 1179, height: 2301)
        )
        XCTAssertEqual(safe.width, 2300)
        XCTAssertEqual(safe.height, 1178)
    }

    func testAutomaticDefaultBitrateScalesWithResolutionAndFPS() {
        let b720_30 = StreamSettings.defaultBitrateKbps(width: 1280, height: 720, fps: 30)
        let b1080_60 = StreamSettings.defaultBitrateKbps(width: 1920, height: 1080, fps: 60)
        let bDuo_60 = StreamSettings.defaultBitrateKbps(width: 2600, height: 1904, fps: 60)
        let b4k_120 = StreamSettings.defaultBitrateKbps(width: 3840, height: 2160, fps: 120)

        XCTAssertEqual(b720_30, 5_000)
        XCTAssertEqual(b1080_60, 20_000)
        XCTAssertEqual(bDuo_60, 50_000)
        XCTAssertEqual(b4k_120, 120_000)
        XCTAssertLessThan(b720_30, b1080_60)
        XCTAssertLessThan(b1080_60, bDuo_60)
        XCTAssertLessThan(bDuo_60, b4k_120)
    }

    @MainActor
    func testSyncAutomaticBitrateUpdatesNativeDefaultAndRespectsManualOverride() {
        let store = SettingsStore(defaults: defaults)
        let identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.bitrate.\(UUID().uuidString)")
        defer { identityStore.deleteAll() }
        let model = AppModel(settingsStore: store, identityStore: identityStore)

        model.scenePixelSize = CGSize(width: 2600, height: 1904)
        model.syncAutomaticBitrateIfNeeded()
        XCTAssertEqual(model.settings.bitrateKbps, 50_000)

        var manual = model.settings
        manual.bitrateKbps = 15_000
        manual.hasManualBitrateOverride = true
        model.updateSettings(manual)

        model.scenePixelSize = CGSize(width: 3840, height: 2160)
        model.syncAutomaticBitrateIfNeeded()
        XCTAssertEqual(model.settings.bitrateKbps, 15_000)
    }

    func testHostsAndHiddenAppsPersistence() {
        let store = SettingsStore(defaults: defaults)
        let host = Host(
            name: "Desk PC",
            address: "192.0.2.10",
            httpPort: 47989,
            httpsPort: 47984,
            uniqueId: "0123456789ABCDEF",
            macAddress: "AA:BB:CC:DD:EE:FF",
            isPaired: true,
            currentGameId: 101,
            state: .online
        )
        store.saveHosts([host])
        XCTAssertEqual(store.loadHosts(), [host])

        store.saveHiddenApps([host.id: [101, 202]])
        let hidden = store.loadHiddenApps()
        XCTAssertEqual(hidden[host.id], [101, 202])
    }
}
