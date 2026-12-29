import SwiftUI
import XCTest
@testable import Starlight

final class StreamDeckPictureTests: XCTestCase {
    private let scale: CGFloat = 3
    private let window = CGSize(width: 669, height: 951)
    private var inset: CGFloat { StreamSceneMetrics.cornerClearance(radius: 55 * 3) / 3 }
    private var innerCamera: StreamCameraInputs { StreamCameraInputs(leading: 0, trailing: 0, scale: scale, screen: .inner) }

    private var flatFold: StreamFold {
        StreamFold(frame: CGRect(x: 0, y: window.height / 2, width: window.width, height: 0), isActive: false)
    }

    private var halfOpenFold: StreamFold {
        StreamFold(frame: CGRect(x: 0, y: window.height / 2 - 10, width: window.width, height: 20), isActive: true)
    }

    private func frames(_ pose: StreamPose, fold: StreamFold, aspect: CGFloat, camera: StreamCameraInputs?, hasRail: Bool = false) -> StreamPoseFrames {
        StreamPoseResolver.frames(
            for: pose,
            inputs: StreamPoseInputs(size: window, fold: fold, camera: camera),
            hasRail: hasRail,
            videoAspect: aspect
        )
    }

    private func insideRoundedPanel(_ point: CGPoint, radius: CGFloat) -> Bool {
        let nearX = point.x < radius ? radius : (point.x > window.width - radius ? window.width - radius : point.x)
        let nearY = point.y < radius ? radius : (point.y > window.height - radius ? window.height - radius : point.y)
        return hypot(point.x - nearX, point.y - nearY) <= radius + 0.01
    }

    func testTheInsetIsTheCornerClearanceNotTheFullRadius() {
        XCTAssertEqual(inset, 55 * (1 - 1 / 2.0.squareRoot()), accuracy: 0.001)
        XCTAssertEqual(inset * scale, 48.3, accuracy: 0.05)
    }

    func testUprightPictureAreaIsTheTopHalfBelowABandUnderTheCurvedCornersFullWidth() throws {
        let area = try XCTUnwrap(StreamPoseResolver.deckPictureArea(for: StreamPoseInputs(size: window, fold: flatFold, camera: innerCamera)))
        XCTAssertEqual(area.minX, 0, accuracy: 0.001)
        XCTAssertEqual(area.minY, 55, accuracy: 0.001)
        XCTAssertEqual(area.maxX, window.width, accuracy: 0.001)
        XCTAssertEqual(area.maxY, window.height / 2, accuracy: 0.001)
    }

    func testLaptopPictureAreaStopsAtTheRaisedHalf() throws {
        let area = try XCTUnwrap(StreamPoseResolver.deckPictureArea(for: StreamPoseInputs(size: window, fold: halfOpenFold, camera: innerCamera)))
        XCTAssertEqual(area.minY, 55, accuracy: 0.001)
        XCTAssertEqual(area.maxY, window.height / 2 - 10, accuracy: 0.001)
        XCTAssertEqual(area.minX, 0, accuracy: 0.001)
    }

    func testWholeScreenKeepsTheWholeTopHalf() throws {
        let camera = StreamCameraInputs(leading: 0, trailing: 0, scale: scale, screen: .inner, clearsCorners: false)
        let area = try XCTUnwrap(StreamPoseResolver.deckPictureArea(for: StreamPoseInputs(size: window, fold: flatFold, camera: camera)))
        XCTAssertEqual(area, CGRect(x: 0, y: 0, width: window.width, height: window.height / 2))
    }

    func testThereIsNoDeckPictureAreaOutsideUprightAndLaptopOnTheInnerScreen() {
        let outer = StreamCameraInputs(leading: 0, trailing: 0, scale: scale, screen: .outer)
        XCTAssertNil(StreamPoseResolver.deckPictureArea(for: StreamPoseInputs(size: window, fold: flatFold, camera: outer)))
        XCTAssertNil(StreamPoseResolver.deckPictureArea(for: StreamPoseInputs(size: window, fold: flatFold, camera: nil)))
        XCTAssertNil(StreamPoseResolver.deckPictureArea(for: StreamPoseInputs(size: window, fold: nil, camera: innerCamera)))
        let landscape = CGSize(width: 951, height: 669)
        let book = StreamFold(frame: CGRect(x: landscape.width / 2 - 10, y: 0, width: 20, height: landscape.height), isActive: true)
        XCTAssertNil(StreamPoseResolver.deckPictureArea(for: StreamPoseInputs(size: landscape, fold: book, camera: innerCamera)))
    }

    func testAStreamThatMatchesTheAreaFillsItUpToTheFold() throws {
        let area = try XCTUnwrap(StreamPoseResolver.deckPictureArea(for: StreamPoseInputs(size: window, fold: flatFold, camera: innerCamera)))
        let result = frames(.upright, fold: flatFold, aspect: area.width / area.height, camera: innerCamera)
        XCTAssertEqual(result.video.minX, area.minX, accuracy: 0.01)
        XCTAssertEqual(result.video.minY, area.minY, accuracy: 0.01)
        XCTAssertEqual(result.video.width, area.width, accuracy: 0.01)
        XCTAssertEqual(result.video.maxY, window.height / 2, accuracy: 0.01)
    }

    func testASixteenByNinePictureStaysInsideTheAreaAndOutOfTheCorners() {
        for (pose, fold) in [(StreamPose.upright, flatFold), (.laptop, halfOpenFold)] {
            let result = frames(pose, fold: fold, aspect: 16.0 / 9.0, camera: innerCamera)
            XCTAssertGreaterThanOrEqual(result.video.minX, -0.001, "\(pose)")
            XCTAssertGreaterThanOrEqual(result.video.minY, 55 - 0.001, "\(pose)")
            XCTAssertLessThanOrEqual(result.video.maxX, window.width + 0.001, "\(pose)")
            XCTAssertLessThanOrEqual(result.video.maxY, fold.frame.midY - (fold.isActive ? fold.frame.height / 2 : 0) + 0.001, "\(pose)")
            for corner in [
                CGPoint(x: result.video.minX, y: result.video.minY),
                CGPoint(x: result.video.maxX, y: result.video.minY)
            ] {
                XCTAssertTrue(insideRoundedPanel(corner, radius: 55), "\(pose) corner \(corner)")
            }
        }
    }

    func testTheOldFullWidthPictureWasInTheCorners() {
        let result = frames(.upright, fold: flatFold, aspect: 16.0 / 9.0, camera: nil)
        XCTAssertEqual(result.video.minX, 0, accuracy: 0.001)
        XCTAssertFalse(insideRoundedPanel(CGPoint(x: result.video.minX, y: result.video.minY), radius: 55))
    }

    func testWithoutAnInnerCameraTheTopHalfIsUsedWhole() {
        let outer = StreamCameraInputs(leading: 0, trailing: 0, scale: scale, screen: .outer)
        let result = frames(.upright, fold: flatFold, aspect: 16.0 / 9.0, camera: outer)
        XCTAssertEqual(result.video.minX, 0, accuracy: 0.001)
        XCTAssertEqual(result.video.minY, 0, accuracy: 0.001)
        XCTAssertEqual(result.video.width, window.width, accuracy: 0.001)
    }

    func testFlatInnerLandscapeFillsTheHeightAndOnlyGivesUpTheCurvedSides() {
        let landscape = CGSize(width: 951, height: 669)
        let camera = StreamCameraInputs(leading: 0, trailing: 0, scale: scale, screen: .inner)
        let withRail = StreamPoseResolver.frames(for: .overlay, inputs: StreamPoseInputs(size: landscape, camera: camera), hasRail: true)
        XCTAssertEqual(withRail.video, CGRect(x: 55, y: 0, width: landscape.width - StreamRailMetrics.width - 55, height: landscape.height))
        XCTAssertEqual(withRail.rail, CGRect(x: landscape.width - StreamRailMetrics.width, y: 0, width: StreamRailMetrics.width, height: landscape.height))
        XCTAssertEqual(withRail.controls, withRail.video)

        let withoutRail = StreamPoseResolver.frames(for: .overlay, inputs: StreamPoseInputs(size: landscape, camera: camera), hasRail: false)
        XCTAssertEqual(withoutRail.video, CGRect(x: 55, y: 0, width: landscape.width - 110, height: landscape.height))

        let native = StreamCameraInputs(leading: 0, trailing: 0, scale: scale, screen: .inner, clearsCorners: false)
        let full = StreamPoseResolver.frames(for: .overlay, inputs: StreamPoseInputs(size: landscape, camera: native), hasRail: false)
        XCTAssertEqual(full.video, CGRect(origin: .zero, size: landscape))

        for result in [withRail, withoutRail] {
            for corner in [
                CGPoint(x: result.video.minX, y: result.video.minY),
                CGPoint(x: result.video.maxX, y: result.video.minY),
                CGPoint(x: result.video.minX, y: result.video.maxY),
                CGPoint(x: result.video.maxX, y: result.video.maxY)
            ] {
                let nearX = corner.x < 55 ? 55 : (corner.x > landscape.width - 55 ? landscape.width - 55 : corner.x)
                let nearY = corner.y < 55 ? 55 : (corner.y > landscape.height - 55 ? landscape.height - 55 : corner.y)
                XCTAssertLessThanOrEqual(hypot(corner.x - nearX, corner.y - nearY), 55.01, "corner \(corner)")
            }
        }
    }

    func testPhonesKeepTheOldFlatLayout() {
        let landscape = CGSize(width: 852, height: 393)
        let camera = StreamCameraInputs(leading: 0, trailing: 0, scale: scale, screen: nil)
        let result = StreamPoseResolver.frames(for: .overlay, inputs: StreamPoseInputs(size: landscape, camera: camera), hasRail: false)
        XCTAssertEqual(result.video, CGRect(origin: .zero, size: landscape))
    }

    func testTheRailStaysOffThePictureOnceItReachesTheMiddle() throws {
        let area = try XCTUnwrap(StreamPoseResolver.deckPictureArea(for: StreamPoseInputs(size: window, fold: flatFold, camera: innerCamera)))
        for aspect in [area.width / area.height, CGFloat(16.0 / 9.0), 2752.0 / 1904.0] {
            for pose in [StreamPose.upright, .laptop] {
                let fold = pose == .upright ? flatFold : halfOpenFold
                let result = frames(pose, fold: fold, aspect: aspect, camera: innerCamera, hasRail: true)
                let rail = try XCTUnwrap(result.rail, "\(pose) \(aspect)")
                XCTAssertFalse(rail.intersects(result.video), "\(pose) \(aspect) rail \(rail) video \(result.video)")
                XCTAssertTrue(CGRect(origin: .zero, size: window).contains(rail), "\(pose) \(aspect)")
            }
        }
    }

    private func sizes(_ pose: StreamPose, fold: StreamFold?, size: CGSize? = nil) -> StreamScreenSizes {
        let window = size ?? window
        let metrics = StreamSceneMetrics(windowSize: window, safeAreaInsets: EdgeInsets(), scale: scale)
        return StreamPoseResolver.screenSizes(for: metrics, screen: .inner, fold: fold, pose: pose, hasRail: true)
    }

    func testTheUprightHalfKeepsItsWidthAndGivesUpABandUnderTheCurvedTopCorners() {
        let upright = sizes(.upright, fold: flatFold)
        XCTAssertEqual(upright.safeArea.width, window.width * scale, accuracy: 0.01)
        XCTAssertEqual(upright.safeArea.height, (window.height / 2 - 55) * scale, accuracy: 0.01)
        XCTAssertEqual(upright.native.width, window.width * scale, accuracy: 0.01)
        XCTAssertEqual(upright.native.height, window.height / 2 * scale, accuracy: 0.01)
        let fit = ResolutionPreset.fullNative.dimensions(shape: .fit, nativeSize: upright.native, safeAreaSize: upright.safeArea)
        XCTAssertEqual([fit.width, fit.height], [2000, 1256])
        let whole = ResolutionPreset.fullNative.dimensions(shape: .whole, nativeSize: upright.native, safeAreaSize: upright.safeArea)
        XCTAssertEqual([whole.width, whole.height], [2000, 1424])
    }

    func testAnActiveFoldGivesASmallerPictureAreaInPixels() {
        let flat = sizes(.upright, fold: flatFold)
        let laptop = sizes(.laptop, fold: halfOpenFold)
        XCTAssertEqual(laptop.safeArea.width, flat.safeArea.width, accuracy: 0.01)
        XCTAssertEqual(flat.safeArea.height - laptop.safeArea.height, 10 * scale, accuracy: 0.01)
        XCTAssertEqual(flat.native.height - laptop.native.height, 10 * scale, accuracy: 0.01)
    }

    func testBookAsksForALandscapeBoxBetweenTheColumnsInsteadOfTheTallArea() {
        let landscape = CGSize(width: 951, height: 669)
        let fold = StreamFold(frame: CGRect(x: landscape.width / 2, y: 0, width: 0, height: landscape.height), isActive: true)
        let book = sizes(.book, fold: fold, size: landscape)
        let column = StreamBookMetrics.columnWidth(forWidth: landscape.width)
        XCTAssertEqual(book.safeArea.width, (landscape.width - 2 * column) * scale, accuracy: 0.01)
        XCTAssertEqual(book.safeArea.width / book.safeArea.height, StreamPoseResolver.streamAspectRange.lowerBound, accuracy: 0.001)
        let drawn = StreamPoseResolver.frames(
            for: .book,
            inputs: StreamPoseInputs(size: landscape, fold: fold, camera: innerCamera),
            hasRail: true,
            videoAspect: book.safeArea.width / book.safeArea.height
        )
        XCTAssertEqual(drawn.video.minY, 0, accuracy: 0.01)
        XCTAssertEqual(drawn.video.width * scale, book.safeArea.width, accuracy: 0.01)
        XCTAssertEqual(drawn.video.height * scale, book.safeArea.height, accuracy: 0.01)
    }

    func testAPortraitOverlayGetsALandscapeBoxOnTopWithTheControlsOverTheWholeWindow() {
        let outer = CGSize(width: 466, height: 678)
        let camera = StreamCameraInputs(leading: 0, trailing: 0, scale: scale, screen: .outer)
        let boxed = StreamPoseResolver.frames(for: .overlay, inputs: StreamPoseInputs(size: outer, camera: camera), hasRail: true)
        XCTAssertEqual(boxed.video.minY, 0)
        XCTAssertEqual(boxed.video.width / boxed.video.height, StreamPoseResolver.streamAspectRange.lowerBound, accuracy: 0.001)
        XCTAssertEqual(boxed.controls.height, outer.height)
    }

    func testWholeScreenTurnsTheSplitPosesIntoTheOverlayLayout() {
        for pose in [StreamPose.upright, .laptop, .book] {
            XCTAssertEqual(StreamPoseResolver.layoutPose(pose, wholeScreen: true), .overlay)
            XCTAssertEqual(StreamPoseResolver.layoutPose(pose, wholeScreen: false), pose)
        }
        XCTAssertEqual(StreamPoseResolver.layoutPose(.tent, wholeScreen: true), .tent)
    }

    @MainActor
    private func makeModel() -> (AppModel, ClientIdentityStore, UserDefaults, String) {
        let suite = "starlight.deck.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.deck.\(UUID().uuidString)")
        return (AppModel(settingsStore: SettingsStore(defaults: defaults), identityStore: identityStore), identityStore, defaults, suite)
    }

    @MainActor
    func testTheSettingsRowsStayTheFlatLayoutWhateverTheCurrentScene() {
        let (model, identityStore, defaults, suite) = makeModel()
        model.settings.railMode = .always
        defer {
            identityStore.deleteAll()
            defaults.removePersistentDomain(forName: suite)
        }
        model.hasHinge = true
        let flat = model.screenSizes(for: .inner)
        XCTAssertEqual(flat.native, CGSize(width: 2853 - StreamRailMetrics.width * 3, height: 2007))
        XCTAssertEqual(flat.safeArea, CGSize(width: 2853 - StreamRailMetrics.width * 3 - 165, height: 2007))
        model.updateScene(StreamSceneMetrics(windowSize: window, safeAreaInsets: EdgeInsets(), scale: scale))
        XCTAssertEqual(model.screenSizes(for: .inner), flat)
    }

    @MainActor
    func testAPhoneWithoutAHingeAsksForItsWindow() {
        let (model, identityStore, defaults, suite) = makeModel()
        defer {
            identityStore.deleteAll()
            defaults.removePersistentDomain(forName: suite)
        }
        let portrait = StreamSceneMetrics(windowSize: window, safeAreaInsets: EdgeInsets(), scale: scale)
        let sizes = model.streamSizes(for: portrait, fold: nil, pose: .upright)
        XCTAssertEqual(sizes.nativeForStream, portrait.nativePixels)
        XCTAssertFalse(sizes.usesDeckPicture)
    }

    @MainActor
    func testAutoHideAsksAPhoneForTheWholeWidthBecauseTheRailFloatsOverIt() {
        let (model, identityStore, defaults, suite) = makeModel()
        defer {
            identityStore.deleteAll()
            defaults.removePersistentDomain(forName: suite)
        }
        XCTAssertEqual(model.settings.railMode, .autoHide)
        let landscape = StreamSceneMetrics(
            windowSize: CGSize(width: 874, height: 402),
            safeAreaInsets: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62),
            scale: 3
        )
        let sizes = model.streamSizes(for: landscape, fold: nil, pose: .overlay)
        XCTAssertEqual(sizes.nativeForStream, CGSize(width: 874 * 3, height: 1206))
        XCTAssertEqual(sizes.safePixelSize, CGSize(width: (874 - 2 * 62) * 3, height: 1206))
    }

    @MainActor
    func testAutoHideGivesTheFlatDuoTheWholeInnerScreenButKeepsTheDeckPicture() {
        let (model, identityStore, defaults, suite) = makeModel()
        defer {
            identityStore.deleteAll()
            defaults.removePersistentDomain(forName: suite)
        }
        model.hasHinge = true
        XCTAssertEqual(model.screenSizes(for: .inner).native, CGSize(width: 2853, height: 2007))
        let portrait = StreamSceneMetrics(windowSize: window, safeAreaInsets: EdgeInsets(), scale: scale)
        let upright = model.streamSizes(for: portrait, fold: flatFold, pose: .upright)
        model.settings.railMode = .always
        XCTAssertEqual(model.streamSizes(for: portrait, fold: flatFold, pose: .upright).nativeForStream, upright.nativeForStream)
    }

    @MainActor
    func testAPhoneKeepsTheFittedPictureOutOfTheCameraInset() {
        let (model, identityStore, defaults, suite) = makeModel()
        model.settings.railMode = .always
        defer {
            identityStore.deleteAll()
            defaults.removePersistentDomain(forName: suite)
        }
        let landscape = StreamSceneMetrics(
            windowSize: CGSize(width: 874, height: 402),
            safeAreaInsets: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62),
            scale: 3
        )
        let sizes = model.streamSizes(for: landscape, fold: nil, pose: .overlay)
        XCTAssertEqual(sizes.nativeForStream, CGSize(width: (874 - 68) * 3, height: 1206))
        XCTAssertEqual(sizes.safePixelSize, CGSize(width: (874 - 62 - 68) * 3, height: 1206))

        let inputs = StreamPoseInputs(size: CGSize(width: 874, height: 402), camera: StreamCameraInputs(leading: 62, trailing: 62, scale: 3, screen: nil))
        XCTAssertEqual(StreamPoseResolver.frames(for: .overlay, inputs: inputs, hasRail: true).video, CGRect(x: 62, y: 0, width: 874 - 62 - 68, height: 402))
        var whole = inputs
        whole.camera?.clearsCorners = false
        XCTAssertEqual(StreamPoseResolver.frames(for: .overlay, inputs: whole, hasRail: true).video, CGRect(x: 0, y: 0, width: 874 - 68, height: 402))
    }

    func testRestartIsOfferedOnlyWhenTheShapesDifferEnoughToLeaveABand() {
        XCTAssertTrue(StreamRestartPolicy.offersRestart(currentWidth: 2032, currentHeight: 1176, targetWidth: 1904, targetHeight: 1376))
        XCTAssertFalse(StreamRestartPolicy.offersRestart(currentWidth: 1904, currentHeight: 1376, targetWidth: 1904, targetHeight: 1376))
        XCTAssertFalse(StreamRestartPolicy.offersRestart(currentWidth: 1920, currentHeight: 1376, targetWidth: 1904, targetHeight: 1376))
        XCTAssertFalse(StreamRestartPolicy.offersRestart(currentWidth: 0, currentHeight: 0, targetWidth: 1904, targetHeight: 1376))
        XCTAssertFalse(StreamRestartPolicy.offersRestart(currentWidth: 1904, currentHeight: 1376, targetWidth: 0, targetHeight: 0))
        XCTAssertTrue(StreamRestartPolicy.offersRestart(currentWidth: 1904, currentHeight: 1376, targetWidth: 2032, targetHeight: 1176))
    }

    private func ipadWindow(_ width: CGFloat, _ height: CGFloat) -> StreamSceneMetrics {
        StreamSceneMetrics(windowSize: CGSize(width: width, height: height), safeAreaInsets: EdgeInsets(), scale: 2)
    }

    @MainActor
    func testAWindowThatShrankOnADeviceWithoutAHingeOffersARestartAtTheNewSize() throws {
        let (model, identityStore, defaults, suite) = makeModel()
        model.settings.railMode = .always
        defer {
            identityStore.deleteAll()
            defaults.removePersistentDomain(forName: suite)
        }
        XCTAssertFalse(model.hasHinge)
        let plan = try XCTUnwrap(model.restartPlan(
            metrics: ipadWindow(1194, 500), fold: nil, pose: .overlay, streamWidth: 2384, streamHeight: 1664
        ))
        XCTAssertEqual(plan.sizes.nativeForStream, CGSize(width: 2388 - StreamRailMetrics.width * 2, height: 1000))
        XCTAssertEqual(plan.sizes.safePixelSize, CGSize(width: 2388 - StreamRailMetrics.width * 2, height: 1000))
        XCTAssertFalse(plan.sizes.usesDeckPicture)
        let target = plan.settings.dimensions(nativeSize: plan.sizes.nativeForStream, safeAreaSize: plan.sizes.safePixelSize)
        XCTAssertEqual(target.width, 2248)
        XCTAssertEqual(target.height, 1000)
    }

    @MainActor
    func testAWindowThatChangedLittleOnADeviceWithoutAHingeOffersNoRestart() {
        let (model, identityStore, defaults, suite) = makeModel()
        defer {
            identityStore.deleteAll()
            defaults.removePersistentDomain(forName: suite)
        }
        XCTAssertNil(model.restartPlan(metrics: ipadWindow(1194, 814), fold: nil, pose: .overlay, streamWidth: 2384, streamHeight: 1664))
        XCTAssertNil(model.restartPlan(metrics: ipadWindow(1194, 834), fold: nil, pose: .overlay, streamWidth: 2384, streamHeight: 1664))
        XCTAssertNil(model.restartPlan(metrics: ipadWindow(1194, 500), fold: nil, pose: .overlay, streamWidth: 0, streamHeight: 0))
    }

    @MainActor
    func testACustomResolutionIsNeverRestartedByAWindowChange() {
        let (model, identityStore, defaults, suite) = makeModel()
        defer {
            identityStore.deleteAll()
            defaults.removePersistentDomain(forName: suite)
        }
        model.settings.resolution = .custom
        model.settings.customWidth = 1920
        model.settings.customHeight = 1080
        XCTAssertNil(model.restartPlan(metrics: ipadWindow(1194, 500), fold: nil, pose: .overlay, streamWidth: 1920, streamHeight: 1080))
    }

    @MainActor
    func testTheDuoOffersTheRestartInEveryPoseWhoseShapeDiffersFromTheStream() throws {
        let (model, identityStore, defaults, suite) = makeModel()
        model.settings.railMode = .always
        defer {
            identityStore.deleteAll()
            defaults.removePersistentDomain(forName: suite)
        }
        model.hasHinge = true
        let portrait = StreamSceneMetrics(windowSize: window, safeAreaInsets: EdgeInsets(), scale: scale)
        let plan = try XCTUnwrap(model.restartPlan(metrics: portrait, fold: flatFold, pose: .upright, streamWidth: 2032, streamHeight: 1176))
        XCTAssertEqual(plan.sizes.nativeForStream, CGSize(width: window.width * scale, height: window.height / 2 * scale))
        XCTAssertTrue(plan.sizes.usesDeckPicture)
        XCTAssertNotNil(model.restartPlan(metrics: portrait, fold: flatFold, pose: .laptop, streamWidth: 2032, streamHeight: 1176))
        let landscape = StreamSceneMetrics(windowSize: CGSize(width: 951, height: 669), safeAreaInsets: EdgeInsets(), scale: scale)
        XCTAssertNotNil(model.restartPlan(metrics: landscape, fold: nil, pose: .overlay, streamWidth: 2032, streamHeight: 1176))
        XCTAssertNil(model.restartPlan(metrics: landscape, fold: nil, pose: .overlay, streamWidth: 2648, streamHeight: 2000))
        let whole = try XCTUnwrap(model.restartPlan(metrics: portrait, fold: flatFold, pose: .upright, wholeScreen: true, streamWidth: 2000, streamHeight: 1424))
        XCTAssertFalse(whole.sizes.usesDeckPicture)
    }

    @MainActor
    func testRestartDoesNothingUnlessTheStreamIsRunning() {
        let session = MoonlightSession()
        session.restart(settings: .default, nativeSize: CGSize(width: 1904, height: 1376), safeAreaSize: nil)
        XCTAssertEqual(session.state, .idle)
    }
}
