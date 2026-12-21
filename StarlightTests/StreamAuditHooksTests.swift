import SwiftUI
import XCTest
@testable import Starlight

final class StreamAuditHooksTests: XCTestCase {
    private let window = CGSize(width: 669, height: 951)
    private let scale: CGFloat = 3
    private var innerCamera: StreamCameraInputs { StreamCameraInputs(leading: 0, trailing: 0, scale: scale, screen: .inner) }

    private var flatFold: StreamFold {
        StreamFold(frame: CGRect(x: 0, y: window.height / 2, width: window.width, height: 0), isActive: false)
    }

    @MainActor
    private func makeModel() -> (AppModel, ClientIdentityStore, UserDefaults, String) {
        let suite = "starlight.audit.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.audit.\(UUID().uuidString)")
        return (AppModel(settingsStore: SettingsStore(defaults: defaults), identityStore: identityStore), identityStore, defaults, suite)
    }

    func testTheUprightFramesReportTheAreaTheStreamIsFittedIn() throws {
        let inputs = StreamPoseInputs(size: window, fold: flatFold, camera: innerCamera)
        for hasRail in [false, true] {
            let frames = StreamPoseResolver.frames(for: .upright, inputs: inputs, hasRail: hasRail, videoAspect: 16.0 / 9.0)
            let area = try XCTUnwrap(frames.area)
            XCTAssertEqual(area, StreamPoseResolver.deckPictureArea(for: inputs))
            XCTAssertTrue(area.insetBy(dx: -0.01, dy: -0.01).contains(frames.video), "picture \(frames.video) outside its area \(area)")
            XCTAssertEqual(frames.pictureArea, area)
        }
    }

    func testAStreamWithTheShapeOfTheAreaFillsIt() throws {
        let inputs = StreamPoseInputs(size: window, fold: flatFold, camera: innerCamera)
        let area = try XCTUnwrap(StreamPoseResolver.deckPictureArea(for: inputs))
        let frames = StreamPoseResolver.frames(for: .upright, inputs: inputs, hasRail: true, videoAspect: area.width / area.height)
        XCTAssertEqual(frames.video.width, area.width, accuracy: 0.01)
        XCTAssertEqual(frames.video.height, area.height, accuracy: 0.01)
    }

    func testWhereNothingIsFittedThePictureAreaIsTheVideoFrame() {
        let inputs = StreamPoseInputs(size: CGSize(width: 852, height: 393), fold: nil, camera: nil)
        let frames = StreamPoseResolver.frames(for: .overlay, inputs: inputs, hasRail: true, videoAspect: 16.0 / 9.0)
        XCTAssertNil(frames.area)
        XCTAssertEqual(frames.pictureArea, frames.video)
    }

    func testBookReportsTheRegionBetweenThePadColumns() throws {
        let size = CGSize(width: 951, height: 669)
        let fold = StreamFold(frame: CGRect(x: 455.5, y: 0, width: 40, height: size.height), isActive: true)
        let frames = StreamPoseResolver.frames(
            for: .book,
            inputs: StreamPoseInputs(size: size, fold: fold, camera: innerCamera),
            hasRail: false,
            videoAspect: 16.0 / 9.0
        )
        let area = try XCTUnwrap(frames.area)
        let column = StreamBookMetrics.columnWidth(forWidth: size.width)
        XCTAssertEqual(area.minX, column, accuracy: 0.01)
        XCTAssertEqual(area.width, size.width - 2 * column, accuracy: 0.01)
    }

    @MainActor
    func testScreenSizesCanBeAskedForTheSceneOfTheStreamInsteadOfTheLibraryOne() throws {
        let (model, identityStore, defaults, suite) = makeModel()
        defer {
            identityStore.deleteAll()
            defaults.removePersistentDomain(forName: suite)
        }
        model.hasHinge = true
        model.updateScene(StreamSceneMetrics(windowSize: CGSize(width: 951, height: 669), safeAreaInsets: EdgeInsets(), scale: scale))
        XCTAssertEqual(model.screenSizes(for: .inner).native, StreamScreen.inner.panelPixels)

        let upright = StreamSceneMetrics(windowSize: window, safeAreaInsets: EdgeInsets(), scale: scale)
        let deck = try XCTUnwrap(upright.deckPicturePixels())
        XCTAssertEqual(model.screenSizes(for: .inner, scene: upright).native, deck)
        XCTAssertEqual(model.screenSizes(for: .inner).native, StreamScreen.inner.panelPixels)
    }

    @MainActor
    func testTheDemoAspectInPixelsIsTheSizeTheDemoStreamReports() {
        let (model, identityStore, defaults, suite) = makeModel()
        defer {
            identityStore.deleteAll()
            defaults.removePersistentDomain(forName: suite)
        }
        model.applyLaunchArguments(["-ui-screenshot", "stream", "-demo-aspect", "2034:1398", "-demo-scaling", "fit", "-demo-rail-revealed"])
        XCTAssertEqual(model.demoStreamPixels, CGSize(width: 2034, height: 1398))
        XCTAssertEqual(model.demoVideoAspect, 2034.0 / 1398.0, accuracy: 0.0001)
        XCTAssertEqual(model.settings.videoScaling, .fit)
        XCTAssertTrue(model.demoRailRevealed)
    }

    @MainActor
    func testTheDemoAspectAsARatioIsA1080pStream() {
        let (model, identityStore, defaults, suite) = makeModel()
        defer {
            identityStore.deleteAll()
            defaults.removePersistentDomain(forName: suite)
        }
        model.applyLaunchArguments(["-ui-screenshot", "stream", "-demo-aspect", "4:3"])
        XCTAssertEqual(model.demoStreamPixels, CGSize(width: 1440, height: 1080))
        XCTAssertFalse(model.demoRailRevealed)
    }

    @MainActor
    func testTheDemoSessionCarriesTheStreamSize() {
        let session = MoonlightSession()
        session.enterDemoStreaming(width: 1904, height: 1376)
        XCTAssertEqual(session.stats.width, 1904)
        XCTAssertEqual(session.stats.height, 1376)
        XCTAssertEqual(session.state, .streaming)
    }
}
