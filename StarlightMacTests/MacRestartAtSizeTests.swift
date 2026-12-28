import StarlightCore
import XCTest
@testable import Starlight

final class MacRestartAtSizeTests: XCTestCase {
    @MainActor
    private func makeModel() -> (AppModel, ClientIdentityStore, UserDefaults, String) {
        let suite = "StarlightMacRestartTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let identityStore = ClientIdentityStore(service: suite)
        let model = AppModel(
            settingsStore: SettingsStore(defaults: defaults),
            identityStore: identityStore
        )
        return (model, identityStore, defaults, suite)
    }

    private func macWindow(_ width: CGFloat, _ height: CGFloat, scale: CGFloat = 2) -> StreamSceneMetrics {
        StreamSceneMetrics(
            nativePixels: CGSize(width: width * scale, height: height * scale),
            leadingInsetPixels: 0,
            trailingInsetPixels: 0,
            scale: scale
        )
    }

    @MainActor
    func testResizePastThresholdOffersRestartAtNewPixelSize() throws {
        let (model, identityStore, defaults, suite) = makeModel()
        defer {
            identityStore.deleteAll()
            defaults.removePersistentDomain(forName: suite)
        }

        let plan = try XCTUnwrap(model.restartPlan(
            metrics: macWindow(1180, 500, scale: 2),
            streamWidth: 2360,
            streamHeight: 1520
        ))
        XCTAssertEqual(plan.sizes.nativeForStream, CGSize(width: 2360, height: 1000))
        XCTAssertEqual(plan.sizes.safePixelSize, CGSize(width: 2360, height: 1000))
        XCTAssertFalse(plan.sizes.usesDeckPicture)
        let target = plan.settings.resolution.dimensions(
            nativeSize: plan.sizes.nativeForStream,
            safeAreaSize: plan.sizes.safePixelSize
        )
        XCTAssertEqual(target.width, 2360)
        XCTAssertEqual(target.height, 1000)

        let nonRetina = try XCTUnwrap(model.restartPlan(
            metrics: macWindow(1440, 540, scale: 1),
            streamWidth: 1176,
            streamHeight: 760
        ))
        XCTAssertEqual(nonRetina.sizes.nativeForStream, CGSize(width: 1440, height: 540))
        let nonRetinaTarget = nonRetina.settings.resolution.dimensions(
            nativeSize: nonRetina.sizes.nativeForStream,
            safeAreaSize: nonRetina.sizes.safePixelSize
        )
        XCTAssertEqual(nonRetinaTarget.width, 1440)
        XCTAssertEqual(nonRetinaTarget.height, 536)
    }

    @MainActor
    func testResizeUnderThresholdOffersNoRestart() {
        let (model, identityStore, defaults, suite) = makeModel()
        defer {
            identityStore.deleteAll()
            defaults.removePersistentDomain(forName: suite)
        }

        XCTAssertNil(model.restartPlan(
            metrics: macWindow(1180, 740, scale: 2),
            streamWidth: 2360,
            streamHeight: 1520
        ))
        XCTAssertNil(model.restartPlan(
            metrics: macWindow(1180, 760, scale: 2),
            streamWidth: 2360,
            streamHeight: 1520
        ))
        XCTAssertNil(model.restartPlan(
            metrics: macWindow(1180, 500, scale: 2),
            streamWidth: 0,
            streamHeight: 0
        ))
    }

    @MainActor
    func testCustomResolutionNeverOffersRestartOnWindowResize() {
        let (model, identityStore, defaults, suite) = makeModel()
        defer {
            identityStore.deleteAll()
            defaults.removePersistentDomain(forName: suite)
        }

        model.settings.resolution = .custom
        model.settings.customWidth = 1920
        model.settings.customHeight = 1080

        XCTAssertNil(model.restartPlan(
            metrics: macWindow(1440, 500, scale: 2),
            streamWidth: 1920,
            streamHeight: 1080
        ))
    }

    @MainActor
    func testASixteenByNinePresetNeverOffersRestartOnWindowResize() {
        let (model, identityStore, defaults, suite) = makeModel()
        defer {
            identityStore.deleteAll()
            defaults.removePersistentDomain(forName: suite)
        }

        model.settings.resolution = .p1080
        model.settings.shape = .widescreen
        XCTAssertNil(model.restartPlan(
            metrics: macWindow(1440, 500, scale: 2),
            streamWidth: 1920,
            streamHeight: 1080
        ))
    }

    @MainActor
    func testRestartDoesNothingUnlessStreamIsRunningAndBridgeResetClearsAction() {
        let session = MoonlightSession()
        session.restart(settings: .default, nativeSize: CGSize(width: 2360, height: 1000), safeAreaSize: nil)
        XCTAssertEqual(session.state, .idle)

        let bridge = MacStreamCommandBridge()
        var restarted = false
        bridge.onRestartAtCurrentSize = { restarted = true }
        bridge.onRestartAtCurrentSize?()
        XCTAssertTrue(restarted)
        bridge.reset()
        XCTAssertNil(bridge.onRestartAtCurrentSize)
    }
}
