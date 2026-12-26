import CoreGraphics
import XCTest
@testable import Starlight

final class OnScreenControlsLayoutTests: XCTestCase {
    func testLayoutConfigCodableRoundTrip() throws {
        var config = OnScreenControlsConfiguration(opacity: 0.72, layouts: [:])
        let phoneLayout = OnScreenControlsLayout(placements: [
            .buttonA: OnScreenControlPlacement(id: .buttonA, x: 0.82, y: 0.76, scale: 1.25, isHidden: false),
            .select: OnScreenControlPlacement(id: .select, x: 0.45, y: 0.9, scale: 0.9, isHidden: true),
            .leftStick: OnScreenControlPlacement(id: .leftStick, x: 0.16, y: 0.78, scale: 0.8, isHidden: false)
        ])
        let duoLayout = OnScreenControlsLayout(placements: [
            .buttonA: OnScreenControlPlacement(id: .buttonA, x: 0.9, y: 0.55, scale: 1.0, isHidden: false)
        ])
        config.setLayout(phoneLayout, for: .iPhoneLandscape)
        config.setLayout(duoLayout, for: .duoUpright)

        var settings = StreamSettings.default
        settings.controlLayoutConfig = config

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(StreamSettings.self, from: data)
        XCTAssertEqual(decoded.controlLayoutConfig, config)
        XCTAssertEqual(decoded.controlLayoutConfig.opacity, 0.72, accuracy: 0.0001)
        XCTAssertEqual(decoded.controlLayoutConfig.layout(for: .iPhoneLandscape)?.placements[.select]?.isHidden, true)
        XCTAssertEqual(decoded.controlLayoutConfig.layout(for: .duoUpright)?.placements[.buttonA]?.x ?? 0, 0.9, accuracy: 0.0001)
    }

    func testLegacyStreamSettingsWithoutControlLayoutDecodeToDefaults() throws {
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
        XCTAssertEqual(decoded.controlLayoutConfig, .default)
        XCTAssertEqual(decoded.controlLayoutConfig.opacity, 1.0)
        XCTAssertTrue(decoded.controlLayoutConfig.layouts.isEmpty)
    }

    func testPortraitDeckDefaultsMatchShoulderPairFramesAndDeckBounds() {
        let innerControls = CGRect(x: 0, y: 463, width: 669, height: 488)
        let layout = OnScreenControlsDefaultLayout.defaultLayout(
            style: .portraitDeck,
            level: .full,
            containerSize: innerControls.size
        )
        let (expectedLeft, expectedRight) = OnScreenControlsMetrics.portraitShoulderPairFrames(in: CGRect(origin: .zero, size: innerControls.size))

        let l2 = OnScreenControlsDefaultLayout.frame(for: layout.placements[.l2]!, style: .portraitDeck, containerSize: innerControls.size)
        let l1 = OnScreenControlsDefaultLayout.frame(for: layout.placements[.l1]!, style: .portraitDeck, containerSize: innerControls.size)
        let r1 = OnScreenControlsDefaultLayout.frame(for: layout.placements[.r1]!, style: .portraitDeck, containerSize: innerControls.size)
        let r2 = OnScreenControlsDefaultLayout.frame(for: layout.placements[.r2]!, style: .portraitDeck, containerSize: innerControls.size)

        let actualLeft = l2.union(l1)
        let actualRight = r1.union(r2)
        XCTAssertEqual(actualLeft.minX, expectedLeft.minX, accuracy: 0.5)
        XCTAssertEqual(actualLeft.minY, expectedLeft.minY, accuracy: 0.5)
        XCTAssertEqual(actualLeft.maxX, expectedLeft.maxX, accuracy: 0.5)
        XCTAssertEqual(actualLeft.maxY, expectedLeft.maxY, accuracy: 0.5)
        XCTAssertEqual(actualRight.minX, expectedRight.minX, accuracy: 0.5)
        XCTAssertEqual(actualRight.minY, expectedRight.minY, accuracy: 0.5)
        XCTAssertEqual(actualRight.maxX, expectedRight.maxX, accuracy: 0.5)
        XCTAssertEqual(actualRight.maxY, expectedRight.maxY, accuracy: 0.5)

        let gap = OnScreenControlsMetrics.portraitShoulderGap(in: CGRect(origin: .zero, size: innerControls.size))
        XCTAssertFalse(l1.insetBy(dx: 0.5, dy: 0.5).intersects(gap))
        XCTAssertFalse(r1.insetBy(dx: 0.5, dy: 0.5).intersects(gap))

        let home = OnScreenControlsDefaultLayout.frame(for: layout.placements[.home]!, style: .portraitDeck, containerSize: innerControls.size)
        XCTAssertEqual(home.midX, innerControls.width / 2, accuracy: 0.5)
    }

    func testOverlayDefaultsMatchWideAndNarrowPlacements() {
        let wideSize = CGSize(width: 883, height: 669)
        let wide = OnScreenControlsDefaultLayout.defaultLayout(style: .overlay, level: .full, containerSize: wideSize)
        let wideHome = OnScreenControlsDefaultLayout.frame(for: wide.placements[.home]!, style: .overlay, containerSize: wideSize)
        XCTAssertEqual(wideHome.midX, wideSize.width / 2, accuracy: 0.5)
        XCTAssertEqual(wideHome.maxY, wideSize.height - 32, accuracy: 0.5)

        let wideA = OnScreenControlsDefaultLayout.frame(for: wide.placements[.buttonA]!, style: .overlay, containerSize: wideSize)
        let wideStick = OnScreenControlsDefaultLayout.frame(for: wide.placements[.rightStick]!, style: .overlay, containerSize: wideSize)
        XCTAssertEqual(wideStick.maxY, wideSize.height - 16, accuracy: 0.5)
        XCTAssertEqual(wideStick.maxX, wideSize.width - 16, accuracy: 0.5)
        XCTAssertLessThan(wideA.maxY, wideStick.minY)

        let shortSize = CGSize(width: 678, height: 394)
        let short = OnScreenControlsDefaultLayout.defaultLayout(style: .overlay, level: .full, containerSize: shortSize)
        let shortA = OnScreenControlsDefaultLayout.frame(for: short.placements[.buttonA]!, style: .overlay, containerSize: shortSize)
        XCTAssertEqual(shortA.width, 44 * 0.8, accuracy: 0.1)

        let portraitSize = CGSize(width: 402, height: 874)
        let portrait = OnScreenControlsDefaultLayout.defaultLayout(style: .overlay, level: .full, containerSize: portraitSize)
        let portraitHome = OnScreenControlsDefaultLayout.frame(for: portrait.placements[.home]!, style: .overlay, containerSize: portraitSize)
        let portraitUp = OnScreenControlsDefaultLayout.frame(for: portrait.placements[.dpadUp]!, style: .overlay, containerSize: portraitSize)
        XCTAssertLessThan(portraitHome.maxY, portraitUp.minY)
    }

    func testSplitColumnsDefaultsStayInsideOuterBookColumns() {
        let bookSize = CGSize(width: 951, height: 669)
        let columnWidth = StreamBookMetrics.columnWidth(forWidth: bookSize.width)
        let style = OnScreenControlsStyle.splitColumns(columnWidth: columnWidth)
        let layout = OnScreenControlsDefaultLayout.defaultLayout(style: style, level: .full, containerSize: bookSize)
        let centerArea = CGRect(x: columnWidth, y: 0, width: bookSize.width - 2 * columnWidth, height: bookSize.height)

        for placement in layout.placements.values {
            let frame = OnScreenControlsDefaultLayout.frame(for: placement, style: style, containerSize: bookSize)
            XCTAssertFalse(
                frame.insetBy(dx: 0.5, dy: 0.5).intersects(centerArea),
                "\(placement.id) frame \(frame) overlapped video column \(centerArea)"
            )
            XCTAssertGreaterThanOrEqual(frame.minX, -0.5)
            XCTAssertLessThanOrEqual(frame.maxX, bookSize.width + 0.5)
            XCTAssertGreaterThanOrEqual(frame.minY, 15.5)
            XCTAssertLessThanOrEqual(frame.maxY, bookSize.height - 15.5)
        }
    }

    func testPerShapeKeysResolveEveryDeviceAndDuoPose() {
        XCTAssertEqual(
            OnScreenControlLayoutShape.resolve(pose: .overlay, screen: nil, isPad: false, hasHinge: false, size: CGSize(width: 402, height: 874)),
            .iPhonePortrait
        )
        XCTAssertEqual(
            OnScreenControlLayoutShape.resolve(pose: .overlay, screen: nil, isPad: false, hasHinge: false, size: CGSize(width: 874, height: 402)),
            .iPhoneLandscape
        )
        XCTAssertEqual(
            OnScreenControlLayoutShape.resolve(pose: .overlay, screen: nil, isPad: true, hasHinge: false, size: CGSize(width: 1194, height: 834)),
            .iPad
        )
        XCTAssertEqual(
            OnScreenControlLayoutShape.resolve(pose: .overlay, screen: .outer, isPad: false, hasHinge: true, size: CGSize(width: 678, height: 466)),
            .duoOuter
        )
        XCTAssertEqual(
            OnScreenControlLayoutShape.resolve(pose: .overlay, screen: .inner, isPad: false, hasHinge: true, size: CGSize(width: 951, height: 669)),
            .duoFlat
        )
        XCTAssertEqual(
            OnScreenControlLayoutShape.resolve(pose: .upright, screen: .inner, isPad: false, hasHinge: true, size: CGSize(width: 669, height: 951)),
            .duoUpright
        )
        XCTAssertEqual(
            OnScreenControlLayoutShape.resolve(pose: .laptop, screen: .inner, isPad: false, hasHinge: true, size: CGSize(width: 669, height: 951)),
            .duoLaptop
        )
        XCTAssertEqual(
            OnScreenControlLayoutShape.resolve(pose: .book, screen: .inner, isPad: false, hasHinge: true, size: CGSize(width: 951, height: 669)),
            .duoBook
        )
    }

    func testClampKeepsControlInsideSafeAreaAndOffCameraAndHinge() {
        let safe = CGRect(x: 20, y: 16, width: 600, height: 360)
        let controlSize = CGSize(width: 44, height: 44)

        let topLeft = OnScreenControlsLayoutGeometry.clamp(center: CGPoint(x: -50, y: -10), controlSize: controlSize, safeBounds: safe)
        XCTAssertEqual(topLeft.x, safe.minX + 22, accuracy: 0.01)
        XCTAssertEqual(topLeft.y, safe.minY + 22, accuracy: 0.01)

        let bottomRight = OnScreenControlsLayoutGeometry.clamp(center: CGPoint(x: 900, y: 700), controlSize: controlSize, safeBounds: safe)
        XCTAssertEqual(bottomRight.x, safe.maxX - 22, accuracy: 0.01)
        XCTAssertEqual(bottomRight.y, safe.maxY - 22, accuracy: 0.01)

        let hinge = CGRect(x: 310, y: 0, width: 20, height: 400)
        let pushedLeft = OnScreenControlsLayoutGeometry.clamp(
            center: CGPoint(x: 315, y: 200),
            controlSize: controlSize,
            safeBounds: safe,
            avoidRects: [hinge]
        )
        XCTAssertLessThanOrEqual(pushedLeft.x + 22, hinge.minX + 0.01)

        let pushedRight = OnScreenControlsLayoutGeometry.clamp(
            center: CGPoint(x: 326, y: 200),
            controlSize: controlSize,
            safeBounds: safe,
            avoidRects: [hinge]
        )
        XCTAssertGreaterThanOrEqual(pushedRight.x - 22, hinge.maxX - 0.01)

        let camera = CGRect(x: 20, y: 16, width: 120, height: 40)
        let clearedCamera = OnScreenControlsLayoutGeometry.clamp(
            center: CGPoint(x: 60, y: 36),
            controlSize: controlSize,
            safeBounds: safe,
            avoidRects: [camera]
        )
        let clearedFrame = CGRect(x: clearedCamera.x - 22, y: clearedCamera.y - 22, width: 44, height: 44)
        XCTAssertFalse(clearedFrame.insetBy(dx: 0.5, dy: 0.5).intersects(camera))
        XCTAssertTrue(safe.contains(clearedFrame))
    }

    func testSnapToSafeAreaEdgesAndLightGrid() {
        let safe = CGRect(x: 16, y: 16, width: 640, height: 320)
        let controlSize = CGSize(width: 44, height: 44)

        let nearLeftEdge = OnScreenControlsLayoutGeometry.snapAndClamp(
            center: CGPoint(x: 16 + 22 + 6, y: 16 + 66),
            controlSize: controlSize,
            safeBounds: safe
        )
        XCTAssertEqual(nearLeftEdge.center.x, 16 + 22, accuracy: 0.01)
        XCTAssertEqual(nearLeftEdge.snappedVerticalGuide, safe.minX)

        let nearGrid = OnScreenControlsLayoutGeometry.snapAndClamp(
            center: CGPoint(x: 16 + 163, y: 16 + 114),
            controlSize: controlSize,
            safeBounds: safe
        )
        XCTAssertEqual(nearGrid.center.x, 16 + 160, accuracy: 0.01)
        XCTAssertEqual(nearGrid.center.y, 16 + 112, accuracy: 0.01)
    }

    func testResetRestoresOnlyTargetShape() {
        var config = OnScreenControlsConfiguration.default
        let movedA = OnScreenControlsLayout(placements: [
            .buttonA: OnScreenControlPlacement(id: .buttonA, x: 0.65, y: 0.45, scale: 1.4, isHidden: false)
        ])
        config.setLayout(movedA, for: .iPhoneLandscape)
        config.setLayout(movedA, for: .duoUpright)

        config.resetLayout(for: .iPhoneLandscape)

        XCTAssertNil(config.layout(for: .iPhoneLandscape))
        XCTAssertEqual(config.layout(for: .duoUpright), movedA)
    }

    @MainActor
    func testUpdateControlLayoutConfigDoesNotOverwriteUnrelatedPersistedSettings() {
        let suite = "starlight.test.controlLayout.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(defaults: defaults)
        var initial = StreamSettings.default
        initial.railMode = .autoHide
        store.saveSettings(initial)

        let model = AppModel(settingsStore: store)
        model.settings.railMode = .always

        var updated = OnScreenControlsConfiguration.default
        updated.opacity = 0.65
        model.updateControlLayoutConfig(updated)

        let reloaded = store.loadSettings()
        XCTAssertEqual(reloaded.railMode, .autoHide)
        XCTAssertEqual(reloaded.controlLayoutConfig.opacity, 0.65, accuracy: 0.0001)
    }
}
