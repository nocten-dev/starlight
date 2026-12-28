import CoreGraphics
import Foundation
import XCTest
@testable import Starlight

final class DuoPosePresetsTests: XCTestCase {
    func testAvailableModesPerPoseKeepOuterAndIPhoneWithoutSwitcher() {
        XCTAssertEqual(
            StreamDeckPolicy.availableModes(for: .book, hasHinge: true),
            [.gamepad, .trackpad, .stats, .keyboard]
        )
        XCTAssertEqual(
            StreamDeckPolicy.availableModes(for: .laptop, hasHinge: true),
            [.gamepad, .trackpad, .stats, .keyboard]
        )
        XCTAssertEqual(
            StreamDeckPolicy.availableModes(for: .upright, hasHinge: true),
            [.gamepad, .trackpad, .stats, .keyboard]
        )
        XCTAssertEqual(
            StreamDeckPolicy.availableModes(for: .tent, hasHinge: true),
            [.none, .stats, .keyboard]
        )
        XCTAssertEqual(StreamDeckPolicy.availableModes(for: .overlay, hasHinge: true), [])
        XCTAssertFalse(StreamDeckPolicy.showsSwitcher(for: .overlay, hasHinge: true))
        XCTAssertFalse(StreamDeckPolicy.showsSwitcher(for: .overlay, hasHinge: false))
        XCTAssertFalse(StreamDeckPolicy.showsSwitcher(for: .book, hasHinge: false))
    }

    func testDuoPosePresetKeysResolveEveryDuoPoseAndNilWithoutHinge() {
        XCTAssertNil(
            DuoPosePresetKey.resolve(pose: .overlay, screen: nil, hasHinge: false, size: CGSize(width: 874, height: 402))
        )
        XCTAssertEqual(
            DuoPosePresetKey.resolve(pose: .book, screen: .inner, hasHinge: true, size: CGSize(width: 951, height: 669)),
            .book
        )
        XCTAssertEqual(
            DuoPosePresetKey.resolve(pose: .laptop, screen: .inner, hasHinge: true, size: CGSize(width: 669, height: 951)),
            .laptop
        )
        XCTAssertEqual(
            DuoPosePresetKey.resolve(pose: .upright, screen: .inner, hasHinge: true, size: CGSize(width: 669, height: 951)),
            .upright
        )
        XCTAssertEqual(
            DuoPosePresetKey.resolve(pose: .tent, screen: .outer, hasHinge: true, size: CGSize(width: 678, height: 466)),
            .tent
        )
        XCTAssertEqual(
            DuoPosePresetKey.resolve(pose: .overlay, screen: .outer, hasHinge: true, size: CGSize(width: 466, height: 678)),
            .outerUpright
        )
        XCTAssertEqual(
            DuoPosePresetKey.resolve(pose: .overlay, screen: .outer, hasHinge: true, size: CGSize(width: 678, height: 466)),
            .outerSideways
        )
        XCTAssertEqual(
            DuoPosePresetKey.resolve(pose: .overlay, screen: .inner, hasHinge: true, size: CGSize(width: 951, height: 669)),
            .flat
        )
    }

    func testPerPosePresetsRememberDeckModeAndTouchModeIndependently() throws {
        var presets = DuoPosePresets.empty
        presets.update(deckMode: .stats, touchMode: .direct, for: .book)
        presets.update(deckMode: .trackpad, touchMode: .touch, for: .laptop)
        presets.update(deckMode: .keyboard, touchMode: .trackpad, for: .tent)
        presets.update(touchMode: .direct, for: .outerSideways)
        presets.update(touchMode: .touch, for: .outerUpright)

        var settings = StreamSettings.default
        settings.duoPosePresets = presets

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(StreamSettings.self, from: data)
        XCTAssertEqual(decoded.duoPosePresets, presets)

        XCTAssertEqual(
            DuoPosePresetPolicy.resolvedDeckMode(for: .book, pose: .book, hasHinge: true, presets: decoded.duoPosePresets),
            .stats
        )
        XCTAssertEqual(
            DuoPosePresetPolicy.resolvedDeckMode(for: .laptop, pose: .laptop, hasHinge: true, presets: decoded.duoPosePresets),
            .trackpad
        )
        XCTAssertEqual(
            DuoPosePresetPolicy.resolvedDeckMode(for: .tent, pose: .tent, hasHinge: true, presets: decoded.duoPosePresets),
            .keyboard
        )
        XCTAssertEqual(
            DuoPosePresetPolicy.resolvedTouchMode(for: .book, fallback: .trackpad, presets: decoded.duoPosePresets),
            .direct
        )
        XCTAssertEqual(
            DuoPosePresetPolicy.resolvedTouchMode(for: .outerSideways, fallback: .trackpad, presets: decoded.duoPosePresets),
            .direct
        )
        XCTAssertEqual(
            DuoPosePresetPolicy.resolvedTouchMode(for: .outerUpright, fallback: .trackpad, presets: decoded.duoPosePresets),
            .touch
        )
    }

    func testTentRejectsUnsupportedDeckPresetAndFallsBackToNone() {
        var presets = DuoPosePresets.empty
        presets.update(deckMode: .gamepad, for: .tent)

        XCTAssertEqual(
            DuoPosePresetPolicy.resolvedDeckMode(for: .tent, pose: .tent, hasHinge: true, presets: presets),
            .none
        )
    }

    func testLegacySettingsDecodeToEmptyDuoPosePresetsAndStayLocalOnICloudSync() throws {
        let json = """
        {
          "resolution": "fullNative",
          "customWidth": 1920,
          "customHeight": 1080,
          "fps": 60,
          "bitrateKbps": 20000,
          "codec": "auto",
          "enableHDR": false,
          "framePacing": "lowestLatency",
          "videoScaling": "fill",
          "touchMode": "trackpad",
          "onScreenControls": "auto",
          "multiController": true,
          "swapABXYButtons": false,
          "optimizeGameSettings": true,
          "playAudioOnPC": false,
          "audioChannels": "stereo",
          "showStatsOverlay": false
        }
        """
        let decoded = try JSONDecoder().decode(StreamSettings.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.duoPosePresets, .empty)

        var local = decoded
        local.duoPosePresets.update(deckMode: .stats, touchMode: .direct, for: .book)
        var remoteSource = StreamSettings.default
        remoteSource.enableHDR = true
        let remoteRecord = SyncedSettingsRecord(
            settings: SyncedSettingsPayload(from: remoteSource),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_500)
        )
        let merged = CloudSyncMerger.mergeSettings(
            localSettings: local,
            localUpdatedAt: Date(timeIntervalSince1970: 1_700_000_100),
            remoteRecord: remoteRecord,
            now: Date(timeIntervalSince1970: 1_700_000_500)
        )
        XCTAssertTrue(merged.settings.enableHDR)
        XCTAssertEqual(merged.settings.duoPosePresets, local.duoPosePresets)
    }

    @MainActor
    func testAppModelUpdateDuoPosePresetPersistsOnlyPresetsLocally() {
        let suite = "starlight.test.duopose.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(defaults: defaults)
        var initial = StreamSettings.default
        initial.railMode = .autoHide
        store.saveSettings(initial)

        let fakeKVS = FakeCloudKeyValueBacking()
        let model = AppModel(settingsStore: store, cloudBacking: fakeKVS)
        model.settings.railMode = .always

        model.updateDuoPosePreset(for: .book, deckMode: .stats, touchMode: .direct)
        model.updateDuoPosePreset(for: .laptop, deckMode: .trackpad)

        let reloaded = store.loadSettings()
        XCTAssertEqual(reloaded.railMode, .autoHide)
        XCTAssertEqual(reloaded.duoPosePresets.preset(for: .book)?.deckMode, .stats)
        XCTAssertEqual(reloaded.duoPosePresets.preset(for: .book)?.touchMode, .direct)
        XCTAssertEqual(reloaded.duoPosePresets.preset(for: .laptop)?.deckMode, .trackpad)
        XCTAssertTrue(fakeKVS.allKeys.isEmpty)
    }
}
