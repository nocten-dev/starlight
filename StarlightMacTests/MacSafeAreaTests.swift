import AppKit
import StarlightCore
import XCTest
@testable import Starlight

final class MacSafeAreaTests: XCTestCase {
    private let mbp14Frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let mbp14SafeArea = MacDisplaySafeArea.from(
        screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        safeAreaInsets: NSEdgeInsets(top: 37, left: 0, bottom: 0, right: 0),
        auxiliaryTopLeftArea: CGRect(x: 0, y: 945, width: 650, height: 37),
        auxiliaryTopRightArea: CGRect(x: 862, y: 945, width: 650, height: 37),
        scale: 2
    )

    func testNotchedDisplayComputesBelowNotchSafeAreaSize() {
        XCTAssertTrue(mbp14SafeArea.hasNotch)
        XCTAssertEqual(mbp14SafeArea.nativePixelSize, CGSize(width: 3024, height: 1964))
        XCTAssertEqual(mbp14SafeArea.safeAreaPixelSize, CGSize(width: 3024, height: 1890))
        XCTAssertEqual(mbp14SafeArea.safeScreenRect, CGRect(x: 0, y: 0, width: 1512, height: 945))

        let nativeDims = ResolutionPreset.fullNative.dimensions(
            nativeSize: mbp14SafeArea.nativePixelSize,
            safeAreaSize: mbp14SafeArea.safeAreaPixelSize
        )
        let safeDims = ResolutionPreset.safeArea.dimensions(
            nativeSize: mbp14SafeArea.nativePixelSize,
            safeAreaSize: mbp14SafeArea.safeAreaPixelSize
        )
        XCTAssertEqual(nativeDims.width, 3024)
        XCTAssertEqual(nativeDims.height, 1960)
        XCTAssertEqual(safeDims.width, 3024)
        XCTAssertEqual(safeDims.height, 1888)
    }

    func testAuxiliaryTopAreaFallbackDetectsNotchHeight() {
        let air13 = MacDisplaySafeArea.from(
            screenFrame: CGRect(x: 0, y: 0, width: 1280, height: 832),
            safeAreaInsets: NSEdgeInsets(),
            auxiliaryTopLeftArea: CGRect(x: 0, y: 800, width: 540, height: 32),
            auxiliaryTopRightArea: CGRect(x: 740, y: 800, width: 540, height: 32),
            scale: 2
        )
        XCTAssertTrue(air13.hasNotch)
        XCTAssertEqual(air13.topInsetPoints, 32)
        XCTAssertEqual(air13.nativePixelSize, CGSize(width: 2560, height: 1664))
        XCTAssertEqual(air13.safeAreaPixelSize, CGSize(width: 2560, height: 1600))

        let safeDims = ResolutionPreset.safeArea.dimensions(
            nativeSize: air13.nativePixelSize,
            safeAreaSize: air13.safeAreaPixelSize
        )
        XCTAssertEqual(safeDims.width, 2560)
        XCTAssertEqual(safeDims.height, 1600)
    }

    func testDisplayWithoutNotchEqualsNative() {
        let external1x = MacDisplaySafeArea.from(
            screenFrame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
            safeAreaInsets: NSEdgeInsets(),
            auxiliaryTopLeftArea: nil,
            auxiliaryTopRightArea: nil,
            scale: 1
        )
        XCTAssertFalse(external1x.hasNotch)
        XCTAssertEqual(external1x.safeAreaPixelSize, external1x.nativePixelSize)

        let metrics = external1x.sceneMetrics(
            windowContentSize: CGSize(width: 2560, height: 1440),
            windowFrameInScreen: CGRect(x: 0, y: 0, width: 2560, height: 1440),
            isFullScreen: true,
            scale: 1
        )
        XCTAssertEqual(metrics.topInsetPixels, 0)
        XCTAssertEqual(metrics.safeRect(screen: nil).rect.size, CGSize(width: 2560, height: 1440))

        let retinaNoNotch = MacDisplaySafeArea.from(
            screenFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            safeAreaInsets: NSEdgeInsets(),
            auxiliaryTopLeftArea: .zero,
            auxiliaryTopRightArea: .zero,
            scale: 2
        )
        XCTAssertFalse(retinaNoNotch.hasNotch)
        XCTAssertEqual(retinaNoNotch.safeAreaPixelSize, CGSize(width: 3840, height: 2160))
    }

    func testFullScreenBehindNotchSubtractsNotchAndAlreadyBelowNotchDoesNotDoubleSubtract() {
        let behindNotch = mbp14SafeArea.sceneMetrics(
            windowContentSize: mbp14Frame.size,
            windowFrameInScreen: mbp14Frame,
            isFullScreen: true,
            scale: 2
        )
        XCTAssertEqual(behindNotch.nativePixels, CGSize(width: 3024, height: 1964))
        XCTAssertEqual(behindNotch.topInsetPixels, 74)
        XCTAssertEqual(behindNotch.safeRect(screen: nil).rect.size, CGSize(width: 3024, height: 1890))

        let belowNotchFrame = CGRect(x: 0, y: 0, width: 1512, height: 945)
        let alreadyBelow = mbp14SafeArea.sceneMetrics(
            windowContentSize: belowNotchFrame.size,
            windowFrameInScreen: belowNotchFrame,
            isFullScreen: true,
            scale: 2
        )
        XCTAssertEqual(alreadyBelow.nativePixels, CGSize(width: 3024, height: 1890))
        XCTAssertEqual(alreadyBelow.topInsetPixels, 0)
        XCTAssertEqual(alreadyBelow.safeRect(screen: nil).rect.size, CGSize(width: 3024, height: 1890))

        let withoutFrame = mbp14SafeArea.sceneMetrics(
            windowContentSize: mbp14Frame.size,
            windowFrameInScreen: nil,
            isFullScreen: true,
            scale: 2
        )
        XCTAssertEqual(withoutFrame.topInsetPixels, 74)
        XCTAssertEqual(withoutFrame.safeRect(screen: nil).rect.size, CGSize(width: 3024, height: 1890))
    }

    func testWindowedModeBelowMenuBarHasZeroNotchInset() {
        let windowedFrame = CGRect(x: 100, y: 100, width: 1180, height: 760)
        let metrics = mbp14SafeArea.sceneMetrics(
            windowContentSize: windowedFrame.size,
            windowFrameInScreen: windowedFrame,
            isFullScreen: false,
            scale: 2
        )
        XCTAssertEqual(metrics.nativePixels, CGSize(width: 2360, height: 1520))
        XCTAssertEqual(metrics.topInsetPixels, 0)
        XCTAssertEqual(metrics.safeRect(screen: nil).rect.size, CGSize(width: 2360, height: 1520))
    }

    func testSecondaryNotchedScreenWithOffsetOriginCalculatesOverlap() {
        let offsetScreen = MacDisplaySafeArea.from(
            screenFrame: CGRect(x: 1920, y: 1080, width: 1512, height: 982),
            safeAreaInsets: NSEdgeInsets(top: 37, left: 0, bottom: 0, right: 0),
            auxiliaryTopLeftArea: nil,
            auxiliaryTopRightArea: nil,
            scale: 2
        )
        let fullFrame = CGRect(x: 1920, y: 1080, width: 1512, height: 982)
        let insets = offsetScreen.windowSafeAreaInsets(
            windowContentSize: fullFrame.size,
            windowFrameInScreen: fullFrame,
            isFullScreen: true
        )
        XCTAssertEqual(insets.top, 37)
        XCTAssertEqual(insets.bottom, 0)
    }

    func testStreamSafeAreaTopInsetAppliesOnlyInFullScreenSafeAreaPreset() {
        let notch = NSEdgeInsets(top: 37, left: 0, bottom: 0, right: 0)
        XCTAssertEqual(MacStreamSafeAreaLayout.topInset(shape: .fit, isFullScreen: true, windowSafeAreaInsets: notch), 37)
        XCTAssertEqual(MacStreamSafeAreaLayout.topInset(shape: .fit, isFullScreen: false, windowSafeAreaInsets: notch), 0)
        XCTAssertEqual(MacStreamSafeAreaLayout.topInset(shape: .whole, isFullScreen: true, windowSafeAreaInsets: notch), 0)
        XCTAssertEqual(MacStreamSafeAreaLayout.topInset(shape: .widescreen, isFullScreen: true, windowSafeAreaInsets: notch), 0)
    }

    func testWindowedStreamStartsBelowTheTitleBar() {
        for shape in [VideoShape.fit, .whole, .widescreen] {
            XCTAssertEqual(
                MacStreamSafeAreaLayout.topInset(shape: shape, isFullScreen: false, windowSafeAreaInsets: NSEdgeInsets(), titleBarHeight: 32),
                32
            )
        }
        XCTAssertEqual(
            MacStreamSafeAreaLayout.topInset(shape: .whole, isFullScreen: true, windowSafeAreaInsets: NSEdgeInsets(), titleBarHeight: 32),
            0
        )
        XCTAssertEqual(
            CGRect(x: 100, y: 50, width: 1280, height: 752).belowTitleBar(32),
            CGRect(x: 100, y: 50, width: 1280, height: 720)
        )
    }

    @MainActor
    func testAppModelStreamSizesUsesBelowNotchSafeAreaOnNotchedMac() {
        let suite = "StarlightMacSafeAreaTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let identityStore = ClientIdentityStore(service: suite)
        defer {
            identityStore.deleteAll()
            defaults.removePersistentDomain(forName: suite)
        }

        let model = AppModel(settingsStore: SettingsStore(defaults: defaults), identityStore: identityStore)
        let metrics = mbp14SafeArea.sceneMetrics(
            windowContentSize: mbp14Frame.size,
            windowFrameInScreen: mbp14Frame,
            isFullScreen: true,
            scale: 2
        )
        model.updateScene(metrics)
        XCTAssertEqual(model.scenePixelSize, CGSize(width: 3024, height: 1964))
        XCTAssertEqual(model.sceneSafeAreaPixelSize, CGSize(width: 3024, height: 1890))

        model.settings.resolution = .fullNative
        model.settings.shape = .fit
        let dims = model.currentResolutionDimensions
        XCTAssertEqual(dims.width, 3024)
        XCTAssertEqual(dims.height, 1888)

        let sizes = model.streamSizes(for: metrics)
        XCTAssertEqual(sizes.nativeForStream, CGSize(width: 3024, height: 1964))
        XCTAssertEqual(sizes.safePixelSize, CGSize(width: 3024, height: 1890))
    }
}
