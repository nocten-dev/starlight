import SwiftUI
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
        XCTAssertFalse(loaded.fullColorRange)
    }

    func testFullColorRangeRoundTripAndLegacyDecode() throws {
        let store = SettingsStore(defaults: defaults)
        XCTAssertFalse(StreamSettings.default.fullColorRange)

        var updated = StreamSettings.default
        updated.fullColorRange = true
        store.saveSettings(updated)
        XCTAssertTrue(store.loadSettings().fullColorRange)

        let encoded = try JSONEncoder().encode(updated)
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        raw.removeValue(forKey: "fullColorRange")
        let legacyData = try JSONSerialization.data(withJSONObject: raw)
        let decoded = try JSONDecoder().decode(StreamSettings.self, from: legacyData)
        XCTAssertFalse(decoded.fullColorRange)
    }

    func testFrameRateDecodesOldValuesClampsRangeAndListsDisplayPresets() throws {
        XCTAssertEqual(try JSONDecoder().decode(FrameRateOption.self, from: Data("30".utf8)), .fps30)
        XCTAssertEqual(try JSONDecoder().decode(FrameRateOption.self, from: Data("60".utf8)), .fps60)
        XCTAssertEqual(try JSONDecoder().decode(FrameRateOption.self, from: Data("120".utf8)), .fps120)
        XCTAssertEqual(try JSONDecoder().decode(FrameRateOption.self, from: Data("90".utf8)), FrameRateOption(90))

        // Out-of-range values clamp to minFPS...maxFPS on init and decode.
        XCTAssertEqual(FrameRateOption(0).rawValue, FrameRateOption.minFPS)
        XCTAssertEqual(FrameRateOption(-5).rawValue, FrameRateOption.minFPS)
        XCTAssertEqual(FrameRateOption(999).rawValue, FrameRateOption.maxFPS)
        XCTAssertEqual(try JSONDecoder().decode(FrameRateOption.self, from: Data("4".utf8)).rawValue, FrameRateOption.minFPS)
        XCTAssertEqual(try JSONDecoder().decode(FrameRateOption.self, from: Data("1000".utf8)).rawValue, FrameRateOption.maxFPS)

        // Round-trip a custom frame rate through SettingsStore.
        let store = SettingsStore(defaults: defaults)
        var custom = StreamSettings.default
        custom.fps = FrameRateOption(40)
        custom.innerVideo.fps = FrameRateOption(90)
        store.saveSettings(custom)
        let loaded = store.loadSettings()
        XCTAssertEqual(loaded.fps, FrameRateOption(40))
        XCTAssertEqual(loaded.innerVideo.fps, FrameRateOption(90))

        // Supported presets follow display max refresh rate.
        XCTAssertEqual(FrameRateOption.supported(maxDisplayFPS: 60).map(\.rawValue), [30, 40, 48, 60])
        XCTAssertEqual(FrameRateOption.supported(maxDisplayFPS: 120).map(\.rawValue), [30, 40, 48, 60, 90, 120])
        XCTAssertEqual(FrameRateOption.supported(maxDisplayFPS: 144).map(\.rawValue), [30, 40, 48, 60, 90, 120, 144])
        XCTAssertEqual(FrameRateOption.supported(maxDisplayFPS: 240).map(\.rawValue), [30, 40, 48, 60, 90, 120, 144, 165, 240])
        XCTAssertEqual(FrameRateOption.supported(maxDisplayFPS: 75).map(\.rawValue), [30, 40, 48, 60, 75])
    }

    func testBitrateDefaultScalesAcrossIntermediateAndHighFrameRates() {
        let b1080_30 = StreamSettings.defaultBitrateKbps(width: 1920, height: 1080, fps: 30)
        let b1080_40 = StreamSettings.defaultBitrateKbps(width: 1920, height: 1080, fps: 40)
        let b1080_48 = StreamSettings.defaultBitrateKbps(width: 1920, height: 1080, fps: 48)
        let b1080_60 = StreamSettings.defaultBitrateKbps(width: 1920, height: 1080, fps: 60)
        let b1080_120 = StreamSettings.defaultBitrateKbps(width: 1920, height: 1080, fps: 120)
        XCTAssertEqual(b1080_30, 10_000)
        XCTAssertEqual(b1080_40, 12_000)
        XCTAssertEqual(b1080_48, 15_000)
        XCTAssertEqual(b1080_60, 20_000)
        XCTAssertEqual(b1080_120, 30_000)

        let b1440_60 = StreamSettings.defaultBitrateKbps(width: 2560, height: 1440, fps: 60)
        let b1440_90 = StreamSettings.defaultBitrateKbps(width: 2560, height: 1440, fps: 90)
        let b1440_120 = StreamSettings.defaultBitrateKbps(width: 2560, height: 1440, fps: 120)
        let b1440_165 = StreamSettings.defaultBitrateKbps(width: 2560, height: 1440, fps: 165)
        let b1440_240 = StreamSettings.defaultBitrateKbps(width: 2560, height: 1440, fps: 240)
        XCTAssertEqual(b1440_60, 40_000)
        XCTAssertEqual(b1440_90, 50_000)
        XCTAssertEqual(b1440_120, 60_000)
        XCTAssertEqual(b1440_165, 70_000)
        XCTAssertEqual(b1440_240, 80_000)
    }

    func testStreamConfigurationCarriesArbitraryFPSAndRefreshRate() {
        for fps in [40, 90, 144] {
            let params = NativeStartParameters(
                address: "10.0.0.52",
                appVersion: "7.1.431.-1",
                gfeVersion: nil,
                rtspSessionURL: nil,
                serverCodecModeSupport: Int32(SCM_H264),
                width: 1920,
                height: 1080,
                fps: Int32(fps),
                bitrateKbps: 20_000,
                audioConfiguration: AudioChannelConfiguration.stereo.moonlightAudioConfiguration,
                supportedVideoFormats: Int32(VIDEO_FORMAT_H264),
                colorSpace: Int32(COLORSPACE_REC_709),
                colorRange: Int32(COLOR_RANGE_LIMITED),
                encryptionFlags: 0,
                riKey: Data(repeating: 0x11, count: 16),
                riKeyId: 1
            )
            let config = LimelightConnectionDriver.makeStreamConfiguration(from: params)
            XCTAssertEqual(config.fps, Int32(fps))
            XCTAssertEqual(config.clientRefreshRateX100, Int32(fps * 100))
        }
    }

    func testNativeAndSafeAreaResolutionsAlignDownToEightInLandscape() {
        let full = ResolutionPreset.fullNative.dimensions(nativeSize: CGSize(width: 1179, height: 2556))
        XCTAssertEqual(full.width, 2552)
        XCTAssertEqual(full.height, 1176)

        let safe = ResolutionPreset.safeArea.dimensions(
            nativeSize: CGSize(width: 1179, height: 2556),
            safeAreaSize: CGSize(width: 1179, height: 2301)
        )
        XCTAssertEqual(safe.width, 2296)
        XCTAssertEqual(safe.height, 1176)
    }

    func testEverySizeSentToTheHostAlignsDownToEightAndTheStandardSizesAreUntouched() {
        let panel = StreamScreen.outer.panelPixels
        let outer = ResolutionPreset.fullNative.dimensions(nativeSize: panel)
        let inner = ResolutionPreset.fullNative.dimensions(nativeSize: StreamScreen.inner.panelPixels)
        XCTAssertEqual([outer.width, outer.height], [2032, 1392])
        XCTAssertEqual([inner.width, inner.height], [2848, 2000])

        let custom = ResolutionPreset.custom.dimensions(nativeSize: panel, customWidth: 1923, customHeight: 1081)
        XCTAssertEqual([custom.width, custom.height], [1920, 1080])
        let smallest = ResolutionPreset.custom.dimensions(nativeSize: panel, customWidth: 100, customHeight: 100)
        XCTAssertEqual([smallest.width, smallest.height], [640, 360])
        let standard = ResolutionPreset.custom.dimensions(nativeSize: panel, customWidth: 1920, customHeight: 1080)
        XCTAssertEqual([standard.width, standard.height], [1920, 1080])

        for size in [CGSize(width: 2556, height: 1179), CGSize(width: 2853, height: 2007), CGSize(width: 2034, height: 1398), CGSize(width: 2622, height: 1206)] {
            for preset in [ResolutionPreset.fullNative, .safeArea] {
                let d = preset.dimensions(nativeSize: size, safeAreaSize: size)
                XCTAssertEqual(d.width % 8, 0, "\(preset) \(size)")
                XCTAssertEqual(d.height % 8, 0, "\(preset) \(size)")
                XCTAssertLessThanOrEqual(CGFloat(d.width), max(size.width, size.height))
                XCTAssertLessThanOrEqual(CGFloat(d.height), min(size.width, size.height))
            }
        }

        let fixed = [ResolutionPreset.p720, .p1080, .p1440, .p4k].map { $0.dimensions(nativeSize: panel) }
        XCTAssertEqual(fixed.map { [$0.width, $0.height] }, [[1280, 720], [1920, 1080], [2560, 1440], [3840, 2160]])
        let small = ResolutionPreset.p360.dimensions(nativeSize: panel)
        XCTAssertEqual([small.width, small.height], [640, 360])
    }

    func testSavedCustomSizesAreStoredAlignedAndTheDefaultStaysOneThousandEighty() {
        XCTAssertEqual([StreamSettings.default.customWidth, StreamSettings.default.customHeight], [1920, 1080])
        var untouched = StreamSettings.default
        untouched.clamp()
        XCTAssertEqual(untouched, .default)

        var settings = StreamSettings.default
        settings.customWidth = 1923
        settings.customHeight = 1081
        settings.innerVideo.customWidth = 2561
        settings.innerVideo.customHeight = 1441
        settings.clamp()
        XCTAssertEqual([settings.customWidth, settings.customHeight], [1920, 1080])
        XCTAssertEqual([settings.innerVideo.customWidth, settings.innerVideo.customHeight], [2560, 1440])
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
    private func makeModel() -> (AppModel, ClientIdentityStore) {
        let store = SettingsStore(defaults: defaults)
        let identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.bitrate.\(UUID().uuidString)")
        return (AppModel(settingsStore: store, identityStore: identityStore), identityStore)
    }

    @MainActor
    private func resolvedBitrate(_ model: AppModel) -> Int {
        let dims = model.currentResolutionDimensions
        return model.settings.resolvedBitrateKbps(width: dims.width, height: dims.height)
    }

    @MainActor
    func testAutomaticBitrateFollowsTheWindowAtStreamStartAndManualDoesNot() {
        let (model, identityStore) = makeModel()
        defer { identityStore.deleteAll() }

        model.updateScene(StreamSceneMetrics(windowSize: CGSize(width: 2600, height: 1904), safeAreaInsets: EdgeInsets(), scale: 1))
        XCTAssertEqual(resolvedBitrate(model), 50_000)

        model.updateScene(StreamSceneMetrics(windowSize: CGSize(width: 1932, height: 1146), safeAreaInsets: EdgeInsets(), scale: 1))
        XCTAssertEqual(resolvedBitrate(model), 20_000)

        var manual = model.settings
        manual.applyBitrateSlider(stepIndex: StreamSettings.bitrateStepIndex(for: 15_000), shownKbps: resolvedBitrate(model))
        model.updateSettings(manual)
        model.updateScene(StreamSceneMetrics(windowSize: CGSize(width: 3840, height: 2160), safeAreaInsets: EdgeInsets(), scale: 1))
        XCTAssertEqual(resolvedBitrate(model), 15_000)
    }

    @MainActor
    func testADraftOpenedBeforeAWindowChangeDoesNotWriteAStaleBitrateBack() {
        let (model, identityStore) = makeModel()
        defer { identityStore.deleteAll() }

        model.updateScene(StreamSceneMetrics(windowSize: CGSize(width: 2600, height: 1904), safeAreaInsets: EdgeInsets(), scale: 1))
        let draft = model.settings
        XCTAssertEqual(draft.resolvedBitrateKbps(width: 2600, height: 1904), 50_000)

        model.updateScene(StreamSceneMetrics(windowSize: CGSize(width: 1932, height: 1146), safeAreaInsets: EdgeInsets(), scale: 1))
        model.updateSettings(draft)

        XCTAssertFalse(model.settings.hasManualBitrateOverride)
        XCTAssertEqual(resolvedBitrate(model), 20_000)
    }

    func testOnlyARealChangeOfTheSliderMarksAManualBitrate() {
        var settings = StreamSettings.default
        let shown = 50_000
        settings.applyBitrateSlider(stepIndex: StreamSettings.bitrateStepIndex(for: shown), shownKbps: shown)
        XCTAssertFalse(settings.hasManualBitrateOverride)

        settings.applyBitrateSlider(stepIndex: StreamSettings.bitrateStepIndex(for: shown) - 1, shownKbps: shown)
        XCTAssertTrue(settings.hasManualBitrateOverride)
        XCTAssertEqual(settings.bitrateKbps, 40_000)
        XCTAssertEqual(settings.resolvedBitrateKbps(width: 1920, height: 1080), 40_000)

        settings.resetBitrateToAutomatic()
        XCTAssertFalse(settings.hasManualBitrateOverride)
        XCTAssertEqual(settings.resolvedBitrateKbps(width: 2600, height: 1904), 50_000)
    }

    func testSceneMetricsTreatNativeAsTheWholeWindowAndSubtractInsetsOnce() {
        let insets = EdgeInsets(top: 50, leading: 17, bottom: 34, trailing: 17)
        let whole = StreamSceneMetrics(windowSize: CGSize(width: 678, height: 466), safeAreaInsets: insets, scale: 3)
        XCTAssertEqual(whole.nativePixels, CGSize(width: 2034, height: 1398))

        let inside = StreamSceneMetrics(sizeInsideSafeArea: CGSize(width: 644, height: 382), safeAreaInsets: insets, scale: 3)
        XCTAssertEqual(inside, whole)

        let safeArea = whole.safeAreaPixels(cornerRadiusPixels: StreamScreen.outer.cornerRadiusPixels)
        let native = ResolutionPreset.fullNative.dimensions(nativeSize: whole.nativePixels, safeAreaSize: safeArea)
        let safe = ResolutionPreset.safeArea.dimensions(nativeSize: whole.nativePixels, safeAreaSize: safeArea)
        XCTAssertEqual(native.width, 2032)
        XCTAssertEqual(native.height, 1392)
        XCTAssertEqual(safe.width, 1928)
        XCTAssertEqual(safe.height, 1288)
        XCTAssertEqual(StreamSettings.defaultBitrateKbps(width: 2032, height: 1392, fps: 60), 30_000)
        XCTAssertEqual(StreamSettings.defaultBitrateKbps(width: 2848, height: 2000, fps: 60), 60_000)
    }

    private func settingsWithDistinctScreens() -> StreamSettings {
        var settings = StreamSettings.default
        settings.resolution = .p1080
        settings.fps = .fps30
        settings.innerVideo.resolution = .fullNative
        settings.innerVideo.fps = .fps120
        settings.innerVideo.bitrateKbps = 70_000
        settings.innerVideo.hasManualBitrateOverride = true
        return settings
    }

    func testEachScreenClassifiesFromItsWindowSizeInEitherOrientation() {
        XCTAssertEqual(StreamScreen.classify(nativePixels: CGSize(width: 2034, height: 1398)), .outer)
        XCTAssertEqual(StreamScreen.classify(nativePixels: CGSize(width: 1398, height: 2034)), .outer)
        XCTAssertEqual(StreamScreen.classify(nativePixels: CGSize(width: 2852, height: 2006)), .inner)
        XCTAssertEqual(StreamScreen.classify(nativePixels: CGSize(width: 2007, height: 2853)), .inner)
    }

    func testSettingsSavedBeforeThePictureSettingKeepTheirSizes() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(StreamSettings.default)) as? [String: Any])
        json.removeValue(forKey: "shape")
        json["resolution"] = "p1080"
        var inner = try XCTUnwrap(json["innerVideo"] as? [String: Any])
        inner.removeValue(forKey: "shape")
        inner["resolution"] = "safeArea"
        json["innerVideo"] = inner
        let decoded = try JSONDecoder().decode(StreamSettings.self, from: JSONSerialization.data(withJSONObject: json))

        XCTAssertEqual(decoded.shape, .widescreen)
        XCTAssertEqual(decoded.resolution, .p1080)
        XCTAssertEqual(decoded.innerVideo.shape, .fit)
        XCTAssertEqual(decoded.innerVideo.resolution, .fullNative)
        let outer = StreamScreenSizes(screen: .outer, seen: nil)
        let sent = decoded.dimensions(nativeSize: outer.native, safeAreaSize: outer.safeArea)
        XCTAssertEqual([sent.width, sent.height], [1920, 1080])
        let innerSizes = StreamScreenSizes(screen: .inner, seen: nil, railBeside: true)
        let innerSent = decoded.applying(.inner).dimensions(nativeSize: innerSizes.native, safeAreaSize: innerSizes.safeArea)
        XCTAssertEqual([innerSent.width, innerSent.height], [2480, 2000])

        let roundTrip = try JSONDecoder().decode(StreamSettings.self, from: JSONEncoder().encode(decoded))
        XCTAssertEqual(roundTrip, decoded)
    }

    func testAFixedHeightKeepsThePictureShape() {
        let inner = StreamScreenSizes(screen: .inner, seen: nil, railBeside: true)
        let fit = ResolutionPreset.p1080.dimensions(shape: .fit, nativeSize: inner.native, safeAreaSize: inner.safeArea)
        XCTAssertEqual([fit.width, fit.height], [1336, 1080])
        let wide = ResolutionPreset.p1080.dimensions(shape: .widescreen, nativeSize: inner.native, safeAreaSize: inner.safeArea)
        XCTAssertEqual([wide.width, wide.height], [1920, 1080])
        let native = ResolutionPreset.fullNative.dimensions(shape: .widescreen, nativeSize: inner.native, safeAreaSize: inner.safeArea)
        XCTAssertEqual([native.width, native.height], [2480, 1392])
    }

    func testApplyingAScreenSwapsOnlyTheVideoProfile() {
        var settings = settingsWithDistinctScreens()
        settings.codec = .hevc
        let outer = settings.applying(.outer)
        let inner = settings.applying(.inner)

        XCTAssertEqual(outer, settings)
        XCTAssertEqual(inner.resolution, .fullNative)
        XCTAssertEqual(inner.fps, .fps120)
        XCTAssertEqual(inner.resolvedBitrateKbps(width: 2852, height: 2006), 70_000)
        XCTAssertEqual(outer.resolvedBitrateKbps(width: 1920, height: 1080), 10_000)
        XCTAssertEqual(inner.codec, .hevc)
        XCTAssertEqual(inner.videoScaling, settings.videoScaling)
        XCTAssertEqual(inner.innerVideo, settings.innerVideo)
    }

    @MainActor
    func testStreamStartPicksTheProfileForTheScreenItStartsOnOnlyOnAHingedDevice() {
        let (model, identityStore) = makeModel()
        defer { identityStore.deleteAll() }
        model.updateSettings(settingsWithDistinctScreens())
        let outerPixels = CGSize(width: 2034, height: 1398)
        let innerPixels = CGSize(width: 2852, height: 2006)

        XCTAssertEqual(model.settingsForStream(nativePixels: innerPixels).fps, .fps30)
        XCTAssertEqual(model.settingsForStream(nativePixels: innerPixels).resolution, .p1080)

        model.hasHinge = true
        XCTAssertEqual(model.settingsForStream(nativePixels: outerPixels).fps, .fps30)
        XCTAssertEqual(model.settingsForStream(nativePixels: outerPixels).resolution, .p1080)
        XCTAssertEqual(model.settingsForStream(nativePixels: innerPixels).fps, .fps120)
        XCTAssertEqual(model.settingsForStream(nativePixels: innerPixels).resolution, .fullNative)
    }

    func testSavedSettingsWithoutAnInnerProfileBecomeBothProfiles() throws {
        var legacy = StreamSettings.default
        legacy.resolution = .p1440
        legacy.fps = .fps120
        legacy.bitrateKbps = 40_000
        legacy.hasManualBitrateOverride = true
        let encoded = try JSONEncoder().encode(legacy)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNotNil(object.removeValue(forKey: "innerVideo"))
        defaults.set(try JSONSerialization.data(withJSONObject: object), forKey: SettingsStore.settingsKey)

        let loaded = SettingsStore(defaults: defaults).loadSettings()

        XCTAssertEqual(loaded.resolution, .p1440)
        XCTAssertEqual(loaded.fps, .fps120)
        XCTAssertEqual(loaded.innerVideo, loaded.video)
        XCTAssertEqual(loaded.innerVideo.resolution, .p1440)
        XCTAssertEqual(loaded.innerVideo.bitrateKbps, 40_000)
        XCTAssertTrue(loaded.innerVideo.hasManualBitrateOverride)
    }

    func testBothProfilesSurviveASaveAndLoad() {
        let store = SettingsStore(defaults: defaults)
        var settings = settingsWithDistinctScreens()
        settings.innerVideo.customWidth = 99_999
        store.saveSettings(settings)

        let loaded = store.loadSettings()

        XCTAssertEqual(loaded.resolution, .p1080)
        XCTAssertEqual(loaded.innerVideo.resolution, .fullNative)
        XCTAssertEqual(loaded.innerVideo.bitrateKbps, 70_000)
        XCTAssertEqual(loaded.innerVideo.customWidth, 7680)
    }

    @MainActor
    func testNativeForEachScreenIsThePanelSizeWithNothingMeasured() {
        let outer = StreamScreenSizes(screen: .outer, seen: nil)
        let inner = StreamScreenSizes(screen: .inner, seen: nil)

        XCTAssertEqual(outer.native, CGSize(width: 2034, height: 1398))
        XCTAssertEqual(inner.native, CGSize(width: 2853, height: 2007))
        let outerNative = ResolutionPreset.fullNative.dimensions(nativeSize: outer.native, safeAreaSize: outer.safeArea)
        let innerNative = ResolutionPreset.fullNative.dimensions(nativeSize: inner.native, safeAreaSize: inner.safeArea)
        XCTAssertEqual([outerNative.width, outerNative.height], [2032, 1392])
        XCTAssertEqual([innerNative.width, innerNative.height], [2848, 2000])
    }

    func testTableSafeAreaIsTheCameraStripOnTheOuterPanelAndTheFullHeightBetweenTheCurvesOnTheInnerOne() {
        assertSize(StreamScreenSizes(screen: .outer, seen: nil).safeArea, 2034, outerPictureHeight)
        assertSize(StreamScreenSizes(screen: .inner, seen: nil).safeArea, 2853 - 2 * innerCurve, 2007)

        let outer = StreamScreenSizes(screen: .outer, seen: nil)
        let inner = StreamScreenSizes(screen: .inner, seen: nil)
        let outerSafe = ResolutionPreset.safeArea.dimensions(nativeSize: outer.native, safeAreaSize: outer.safeArea)
        let innerSafe = ResolutionPreset.safeArea.dimensions(nativeSize: inner.native, safeAreaSize: inner.safeArea)
        XCTAssertEqual([outerSafe.width, outerSafe.height], [2032, 1176])
        XCTAssertEqual([innerSafe.width, innerSafe.height], [2520, 2000])
    }

    func testTheOuterSizeIsTheSameWhicheverEdgeHoldsTheBigCornersAndIgnoresTheSideInsets() {
        let table = StreamScreen.outer.tableMetrics
        let withInsets = StreamSceneMetrics(nativePixels: table.nativePixels, leadingInsetPixels: 252, trailingInsetPixels: 0)
        let top = table.safeRect(screen: .outer, bigCornersOnTop: true)
        let bottom = table.safeRect(screen: .outer, bigCornersOnTop: false)
        XCTAssertEqual(top.rect.size, bottom.rect.size)
        XCTAssertEqual(top.edge, .top)
        XCTAssertEqual(bottom.edge, .bottom)
        XCTAssertEqual(withInsets.safeRect(screen: .outer).rect, bottom.rect)
    }

    @MainActor
    func testSafeAreaFollowsTheTableUntilThatScreenIsMeasuredAndNativeNeverFollowsTheWindow() {
        let (model, identityStore) = makeModel()
        model.settings.railMode = .always
        defer { identityStore.deleteAll() }
        let insets = EdgeInsets(top: 50, leading: 0, bottom: 34, trailing: 0)

        XCTAssertEqual(model.screenSizes(for: .outer).safeArea, StreamScreenSizes(screen: .outer, seen: nil).safeArea)
        assertSize(model.screenSizes(for: .inner).safeArea, innerBesideRail.width, innerBesideRail.height)

        model.recordStreamScene(StreamSceneMetrics(windowSize: CGSize(width: 678, height: 466), safeAreaInsets: insets, scale: 3))
        assertSize(model.screenSizes(for: .outer).safeArea, 2034, outerPictureHeight)
        assertSize(model.screenSizes(for: .inner).safeArea, innerBesideRail.width, innerBesideRail.height)

        model.recordStreamScene(StreamSceneMetrics(windowSize: CGSize(width: 951, height: 669), safeAreaInsets: insets, scale: 3))
        assertSize(model.screenSizes(for: .inner).safeArea, innerBesideRail.width, innerBesideRail.height)
        assertSize(model.screenSizes(for: .outer).safeArea, 2034, outerPictureHeight)

        model.recordStreamScene(StreamSceneMetrics(windowSize: CGSize(width: 600, height: 400), safeAreaInsets: insets, scale: 3))
        XCTAssertEqual(model.screenSizes(for: .outer).native, CGSize(width: 2034, height: 1398))
        XCTAssertEqual(model.screenSizes(for: .inner).native, CGSize(width: 2853 - StreamRailMetrics.width * 3, height: 2007))
    }

    private var outerPictureHeight: CGFloat { 1398 - (StreamRailMetrics.horizontalSize.height + 2 * StreamRailMetrics.stripMargin) * 3 }
    @MainActor
    func testSafeAreaOnTheInnerScreenIsThePictureBesideTheRail() {
        let (model, identityStore) = makeModel()
        model.settings.railMode = .always
        defer { identityStore.deleteAll() }
        model.hasHinge = true
        let table = StreamScreen.inner.tableMetrics
        let camera = StreamCameraInputs(leading: 0, trailing: 0, scale: table.scale, screen: .inner)
        let inputs = StreamPoseInputs(size: CGSize(width: table.nativePixels.width / table.scale, height: table.nativePixels.height / table.scale), camera: camera)
        let drawn = StreamPoseResolver.frames(for: .overlay, inputs: inputs, hasRail: true).video

        let sent = model.safeAreaPixels(for: table)
        assertSize(sent, drawn.width * table.scale, drawn.height * table.scale)
        assertSize(sent, innerBesideRail.width, innerBesideRail.height)

        model.settings.railMode = .off
        assertSize(model.safeAreaPixels(for: table), 2853 - 2 * innerCurve, 2007)
    }

    @MainActor
    func testTheOuterSafeAreaKeepsItsSizeBecauseTheRailSitsInTheCameraStrip() {
        let (model, identityStore) = makeModel()
        defer { identityStore.deleteAll() }
        model.hasHinge = true
        let withRail = model.screenSizes(for: .outer).safeArea
        model.settings.railMode = .off
        XCTAssertEqual(model.screenSizes(for: .outer).safeArea, withRail)
        assertSize(withRail, 2034, outerPictureHeight)
    }

    private var innerBesideRail: CGSize {
        CGSize(width: 2853 - StreamRailMetrics.width * 3 - innerCurve, height: 2007)
    }

    private var innerCurve: CGFloat { StreamScreen.inner.cornerRadiusPixels }

    private func assertSize(_ size: CGSize?, _ width: CGFloat, _ height: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        guard let size else { return XCTFail("no size", file: file, line: line) }
        XCTAssertEqual(size.width, width, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(size.height, height, accuracy: 0.01, file: file, line: line)
    }

    func testCornerClearanceIsWhereAnInsetRectangleCornerTouchesTheArc() {
        XCTAssertEqual(StreamSceneMetrics.cornerClearance(radius: 0), 0)
        XCTAssertEqual(StreamSceneMetrics.cornerClearance(radius: 177), 177 * 0.2928932, accuracy: 0.001)
        XCTAssertEqual(StreamSceneMetrics.cornerClearance(radius: 165), 165 * 0.2928932, accuracy: 0.001)
        XCTAssertEqual(StreamScreen.outer.cornerRadiusPixels, 177)
        XCTAssertEqual(StreamScreen.inner.cornerRadiusPixels, 165)
    }

    func testSafeAreaRectangleCornersClearTheDisplayCorners() {
        for screen in StreamScreen.allCases {
            let radius = screen.cornerRadiusPixels
            let sides: [CGFloat] = [0, 51, 120]
            for side in sides {
                let metrics = StreamSceneMetrics(windowSize: CGSize(width: screen.panelPixels.height / 3, height: screen.panelPixels.width / 3), safeAreaInsets: EdgeInsets(top: 50, leading: side / 3, bottom: 34, trailing: side / 3), scale: 3)
                let safe = metrics.safeAreaPixels(cornerRadiusPixels: radius)
                let dx = (metrics.nativePixels.width - safe.width) / 2
                let dy = (metrics.nativePixels.height - safe.height) / 2
                let reach = pow(radius - min(dx, radius), 2) + pow(radius - min(dy, radius), 2)
                XCTAssertLessThanOrEqual(reach, radius * radius + 0.001, "\(screen) side \(side)")
                XCTAssertGreaterThanOrEqual(dx, StreamSceneMetrics.cornerClearance(radius: radius) - 0.001)
                XCTAssertGreaterThanOrEqual(dy, StreamSceneMetrics.cornerClearance(radius: radius) - 0.001)
            }
        }
    }

    func testSafeAreaInsetsTheCameraSideButNotTheStatusBarOrHomeIndicator() {
        let radius = StreamScreen.outer.cornerRadiusPixels
        let clearance = StreamSceneMetrics.cornerClearance(radius: radius)
        let window = CGSize(width: 678, height: 466)

        let camera = StreamSceneMetrics(windowSize: window, safeAreaInsets: EdgeInsets(top: 50, leading: 62, bottom: 34, trailing: 17), scale: 3)
        assertSize(camera.safeAreaPixels(cornerRadiusPixels: radius), 2034 - 62 * 3 - clearance, 1398 - 2 * clearance)

        let overlaysOnly = StreamSceneMetrics(windowSize: window, safeAreaInsets: EdgeInsets(top: 0, leading: 62, bottom: 0, trailing: 17), scale: 3)
        XCTAssertEqual(camera.safeAreaPixels(cornerRadiusPixels: radius), overlaysOnly.safeAreaPixels(cornerRadiusPixels: radius))

        let portrait = StreamSceneMetrics(windowSize: CGSize(width: 466, height: 678), safeAreaInsets: EdgeInsets(top: 50, leading: 0, bottom: 34, trailing: 0), scale: 3)
        assertSize(portrait.safeAreaPixels(cornerRadiusPixels: radius), 1398 - 2 * clearance, 2034 - 2 * clearance)
    }

    @MainActor
    func testStreamStartSafeAreaUsesTheScreenCornersOnlyOnAHingedDevice() {
        let (model, identityStore) = makeModel()
        model.settings.railMode = .always
        defer { identityStore.deleteAll() }
        let scene = StreamSceneMetrics(windowSize: CGSize(width: 678, height: 466), safeAreaInsets: EdgeInsets(top: 50, leading: 17, bottom: 34, trailing: 17), scale: 3)

        assertSize(model.safeAreaPixels(for: scene), 2034 - 17 * 3 - StreamRailMetrics.width * 3, 1398)
        model.settings.railMode = .off
        assertSize(model.safeAreaPixels(for: scene), 2034 - 2 * 51, 1398)
        model.hasHinge = true
        assertSize(model.safeAreaPixels(for: scene), 2034, outerPictureHeight)
    }

    @MainActor
    func testAPortraitSightingNeverReplacesALandscapeOneForTheSameScreen() {
        let (model, identityStore) = makeModel()
        model.settings.railMode = .always
        defer { identityStore.deleteAll() }
        model.hasHinge = true

        model.recordStreamScene(StreamSceneMetrics(windowSize: CGSize(width: 678, height: 466), safeAreaInsets: EdgeInsets(top: 50, leading: 62, bottom: 34, trailing: 17), scale: 3))
        model.updateScene(StreamSceneMetrics(windowSize: CGSize(width: 678, height: 466), safeAreaInsets: EdgeInsets(top: 50, leading: 62, bottom: 34, trailing: 17), scale: 3))
        let landscape = model.screenSizes(for: .outer).safeArea
        let portrait = StreamSceneMetrics(windowSize: CGSize(width: 466, height: 678), safeAreaInsets: EdgeInsets(top: 50, leading: 0, bottom: 34, trailing: 0), scale: 3)
        model.updateScene(portrait)
        model.recordStreamScene(portrait)

        XCTAssertEqual(model.screenSizes(for: .outer).safeArea, landscape)
        let boxWidth = (466 - StreamRailMetrics.width) * 3
        assertSize(model.sceneSafeAreaPixelSize, boxWidth, boxWidth / StreamPoseResolver.streamAspectRange.lowerBound)
    }

    @MainActor
    func testAStreamStartedInPortraitOnTheInnerScreenAsksForTheTopHalf() {
        let (model, identityStore) = makeModel()
        defer { identityStore.deleteAll() }
        model.hasHinge = true
        let portrait = StreamSceneMetrics(windowSize: CGSize(width: 669, height: 951), safeAreaInsets: EdgeInsets(top: 50, leading: 0, bottom: 34, trailing: 0), scale: 3)

        assertSize(model.safeAreaPixels(for: portrait), 2007, (951.0 / 2 - 55) * 3)
    }

    @MainActor
    func testAMeasurementSurvivesARelaunchAndStillWinsOverTheTable() {
        let (first, firstIdentity) = makeModel()
        defer { firstIdentity.deleteAll() }
        first.recordStreamScene(StreamSceneMetrics(windowSize: CGSize(width: 951, height: 669), safeAreaInsets: EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 70), scale: 3))

        let (second, secondIdentity) = makeModel()
        defer { secondIdentity.deleteAll() }
        assertSize(second.screenSizes(for: .inner).safeArea, 2853 - innerCurve - 70 * 3, 2007)
        assertSize(second.screenSizes(for: .outer).safeArea, 2034, outerPictureHeight)
    }

    func testOnlyALandscapeSampleOfTheRightPanelSizeIsStoredAndLoaded() {
        let store = SettingsStore(defaults: defaults)
        let good = StreamSceneMetrics(nativePixels: CGSize(width: 2853, height: 2007), leadingInsetPixels: 0, trailingInsetPixels: 252)
        let portrait = StreamSceneMetrics(nativePixels: CGSize(width: 1398, height: 2034), leadingInsetPixels: 0, trailingInsetPixels: 0)
        let wrongSize = StreamSceneMetrics(nativePixels: CGSize(width: 1800, height: 1200), leadingInsetPixels: 0, trailingInsetPixels: 0)

        store.saveScenes([.inner: good, .outer: portrait])
        XCTAssertEqual(store.loadScenes(), [.inner: good])
        store.saveScenes([.outer: wrongSize])
        XCTAssertEqual(store.loadScenes(), [:])
        defaults.set(Data("not json".utf8), forKey: SettingsStore.scenesKey)
        XCTAssertEqual(store.loadScenes(), [:])
    }

    @MainActor
    func testAWindowThatIsNotTheWholePanelIsNeverRecorded() {
        let (model, identityStore) = makeModel()
        defer { identityStore.deleteAll() }
        model.recordStreamScene(StreamSceneMetrics(windowSize: CGSize(width: 600, height: 400), safeAreaInsets: EdgeInsets(), scale: 3))
        XCTAssertEqual(model.lastSeenScenes, [:])
        XCTAssertEqual(SettingsStore(defaults: defaults).loadScenes(), [:])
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

    func testRailModePersistsAndDefaultsToAutoHideForLegacyData() throws {
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.loadSettings().railMode, .autoHide)

        var settings = StreamSettings.default
        settings.railMode = .always
        store.saveSettings(settings)
        XCTAssertEqual(store.loadSettings().railMode, .always)

        settings.railMode = .off
        store.saveSettings(settings)
        XCTAssertEqual(store.loadSettings().railMode, .off)

        let raw = try XCTUnwrap(defaults.data(forKey: SettingsStore.settingsKey))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        json.removeValue(forKey: "railMode")
        let legacyData = try JSONSerialization.data(withJSONObject: json)
        defaults.set(legacyData, forKey: SettingsStore.settingsKey)

        XCTAssertEqual(store.loadSettings().railMode, .autoHide)
    }
}
