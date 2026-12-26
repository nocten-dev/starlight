import CoreGraphics
import StarlightCore
import XCTest
@testable import Starlight

final class MacPointerModeTests: XCTestCase {
    private let video = CGSize(width: 1920, height: 1080)

    private func position(
        _ x: CGFloat,
        _ y: CGFloat,
        in view: CGSize,
        videoSize: CGSize? = nil,
        mode: MacPointerMode = .absolute,
        scalingMode: VideoScalingMode = .fit,
        isFlipped: Bool = false
    ) -> MacPointerPosition? {
        MacPointerPolicy.position(
            of: CGPoint(x: x, y: y),
            in: view,
            videoSize: videoSize ?? video,
            mode: mode,
            scalingMode: scalingMode,
            isFlipped: isFlipped
        )
    }

    private func pixel(_ x: Int16, _ y: Int16) -> MacPointerPosition {
        MacPointerPosition(x: x, y: y, referenceWidth: 1920, referenceHeight: 1080)
    }

    func testModeIsInactiveWhenStreamIsStoppedOrWindowIsNotKey() {
        XCTAssertEqual(MacPointerPolicy.mode(isStreamActive: false, isCaptured: false, isWindowKey: true), .inactive)
        XCTAssertEqual(MacPointerPolicy.mode(isStreamActive: false, isCaptured: true, isWindowKey: true), .inactive)
        XCTAssertEqual(MacPointerPolicy.mode(isStreamActive: true, isCaptured: false, isWindowKey: false), .inactive)
        XCTAssertEqual(MacPointerPolicy.mode(isStreamActive: true, isCaptured: true, isWindowKey: false), .inactive)
    }

    func testModeSwitchesBetweenRelativeWhenCapturedAndAbsoluteWhenUncaptured() {
        XCTAssertEqual(MacPointerPolicy.mode(isStreamActive: true, isCaptured: true, isWindowKey: true), .relative)
        XCTAssertEqual(MacPointerPolicy.mode(isStreamActive: true, isCaptured: false, isWindowKey: true), .absolute)
    }

    func testLetterboxedPictureMapsAppKitYToTopLeftStreamPixels() {
        let view = CGSize(width: 1920, height: 1200)
        let rect = MacPointerPolicy.drawnVideoRect(in: view, videoSize: video)
        XCTAssertEqual(rect, CGRect(x: 0, y: 60, width: 1920, height: 1080))

        XCTAssertEqual(position(0, 1140, in: view), pixel(0, 0))
        XCTAssertEqual(position(480, 870, in: view), pixel(480, 270))
        XCTAssertEqual(position(960, 600, in: view), pixel(960, 540))
        XCTAssertEqual(position(1920, 60, in: view), pixel(1920, 1080))
    }

    func testPillarboxedPictureMapsInsideSideBars() {
        let view = CGSize(width: 2000, height: 1080)
        let rect = MacPointerPolicy.drawnVideoRect(in: view, videoSize: video)
        XCTAssertEqual(rect, CGRect(x: 40, y: 0, width: 1920, height: 1080))

        XCTAssertEqual(position(40, 1080, in: view), pixel(0, 0))
        XCTAssertEqual(position(1000, 540, in: view), pixel(960, 540))
        XCTAssertEqual(position(1960, 0, in: view), pixel(1920, 1080))
    }

    func testScaledPictureMapsBackToStreamPixels() {
        let view = CGSize(width: 960, height: 600)
        XCTAssertEqual(position(480, 300, in: view), pixel(960, 540))
        XCTAssertEqual(position(240, 435, in: view), pixel(480, 270))
    }

    func testLetterboxAndPillarboxBarsClampToNearestEdge() {
        let letterbox = CGSize(width: 1920, height: 1200)
        XCTAssertEqual(position(100, 1180, in: letterbox), pixel(100, 0))
        XCTAssertEqual(position(100, 20, in: letterbox), pixel(100, 1080))

        let pillarbox = CGSize(width: 2000, height: 1080)
        XCTAssertEqual(position(10, 540, in: pillarbox), pixel(0, 540))
        XCTAssertEqual(position(1990, 540, in: pillarbox), pixel(1920, 540))
    }

    func testOutOfBoundsPointsClampToPictureCorners() {
        let view = CGSize(width: 1920, height: 1200)
        XCTAssertEqual(position(-50, 5000, in: view), pixel(0, 0))
        XCTAssertEqual(position(5000, -50, in: view), pixel(1920, 1080))
    }

    func testFlippedCoordinatesSkipYInversion() {
        let view = CGSize(width: 1920, height: 1200)
        XCTAssertEqual(position(480, 330, in: view, isFlipped: true), pixel(480, 270))
    }

    func testIsOverPictureExcludesLetterboxAndPillarboxBars() {
        let letterbox = CGSize(width: 1920, height: 1200)
        XCTAssertTrue(MacPointerPolicy.isOverPicture(CGPoint(x: 960, y: 600), in: letterbox, videoSize: video))
        XCTAssertTrue(MacPointerPolicy.isOverPicture(CGPoint(x: 0, y: 60), in: letterbox, videoSize: video))
        XCTAssertTrue(MacPointerPolicy.isOverPicture(CGPoint(x: 1920, y: 1140), in: letterbox, videoSize: video))
        XCTAssertFalse(MacPointerPolicy.isOverPicture(CGPoint(x: 960, y: 20), in: letterbox, videoSize: video))
        XCTAssertFalse(MacPointerPolicy.isOverPicture(CGPoint(x: 960, y: 1180), in: letterbox, videoSize: video))

        let pillarbox = CGSize(width: 2000, height: 1080)
        XCTAssertFalse(MacPointerPolicy.isOverPicture(CGPoint(x: 10, y: 540), in: pillarbox, videoSize: video))
        XCTAssertFalse(MacPointerPolicy.isOverPicture(CGPoint(x: 1990, y: 540), in: pillarbox, videoSize: video))
        XCTAssertTrue(MacPointerPolicy.isOverPicture(CGPoint(x: 40, y: 540), in: pillarbox, videoSize: video))
    }

    func testPositionIsNilOutsideAbsoluteModeOrDegenerateView() {
        let view = CGSize(width: 1920, height: 1200)
        XCTAssertNil(position(960, 600, in: view, mode: .inactive))
        XCTAssertNil(position(960, 600, in: view, mode: .relative))
        XCTAssertNil(position(0, 0, in: .zero, mode: .absolute))
    }

    func testBeforeFirstFrameMapsAgainstViewSize() {
        let view = CGSize(width: 1000, height: 500)
        let mapped = position(250, 375, in: view, videoSize: .zero)
        XCTAssertEqual(mapped, MacPointerPosition(x: 250, y: 125, referenceWidth: 1000, referenceHeight: 500))
    }

    func testFillModeMapsIntoHorizontallyCroppedAreaInTallWindow() {
        let view = CGSize(width: 1920, height: 1200)
        let rect = MacPointerPolicy.drawnVideoRect(in: view, videoSize: video, scalingMode: .fill)
        XCTAssertEqual(rect.height, 1200, accuracy: 0.5)
        XCTAssertEqual(rect.minY, 0, accuracy: 0.5)
        XCTAssertLessThan(rect.minX, 0)

        // 16:10 view crops 96 stream pixels off each horizontal edge of a 1920x1080 frame.
        XCTAssertEqual(position(0, 1200, in: view, scalingMode: .fill), pixel(96, 0))
        XCTAssertEqual(position(960, 600, in: view, scalingMode: .fill), pixel(960, 540))
        XCTAssertEqual(position(1920, 0, in: view, scalingMode: .fill), pixel(1824, 1080))

        // Dragging outside the window clamps to the visible cropped edge.
        XCTAssertEqual(position(-50, 600, in: view, scalingMode: .fill), pixel(96, 540))
        XCTAssertEqual(position(2000, 600, in: view, scalingMode: .fill), pixel(1824, 540))
    }

    func testFillModeMapsIntoVerticallyCroppedAreaInWideWindow() {
        let view = CGSize(width: 2400, height: 1080)
        let rect = MacPointerPolicy.drawnVideoRect(in: view, videoSize: video, scalingMode: .fill)
        XCTAssertEqual(rect, CGRect(x: 0, y: -135, width: 2400, height: 1350))

        // 20:9 view crops 108 stream pixels off top and bottom of a 1920x1080 frame.
        XCTAssertEqual(position(0, 1080, in: view, scalingMode: .fill), pixel(0, 108))
        XCTAssertEqual(position(1200, 540, in: view, scalingMode: .fill), pixel(960, 540))
        XCTAssertEqual(position(2400, 0, in: view, scalingMode: .fill), pixel(1920, 972))

        XCTAssertEqual(position(1200, 1200, in: view, scalingMode: .fill), pixel(960, 108))
        XCTAssertEqual(position(1200, -100, in: view, scalingMode: .fill), pixel(960, 972))
    }

    func testStretchModeMapsWholeWindowToFullStream() {
        let view = CGSize(width: 1920, height: 1200)
        let rect = MacPointerPolicy.drawnVideoRect(in: view, videoSize: video, scalingMode: .stretch)
        XCTAssertEqual(rect, CGRect(x: 0, y: 0, width: 1920, height: 1200))

        XCTAssertEqual(position(0, 1200, in: view, scalingMode: .stretch), pixel(0, 0))
        XCTAssertEqual(position(480, 900, in: view, scalingMode: .stretch), pixel(480, 270))
        XCTAssertEqual(position(960, 600, in: view, scalingMode: .stretch), pixel(960, 540))
        XCTAssertEqual(position(1920, 0, in: view, scalingMode: .stretch), pixel(1920, 1080))
        XCTAssertEqual(position(-20, 1300, in: view, scalingMode: .stretch), pixel(0, 0))
        XCTAssertEqual(position(2000, -20, in: view, scalingMode: .stretch), pixel(1920, 1080))
    }

    func testIsOverPictureCoversWholeWindowInFillAndStretchAndRejectsOutside() {
        let view = CGSize(width: 1920, height: 1200)
        for mode in [VideoScalingMode.fill, .stretch] {
            XCTAssertTrue(MacPointerPolicy.isOverPicture(CGPoint(x: 960, y: 20), in: view, videoSize: video, scalingMode: mode))
            XCTAssertTrue(MacPointerPolicy.isOverPicture(CGPoint(x: 960, y: 1180), in: view, videoSize: video, scalingMode: mode))
            XCTAssertFalse(MacPointerPolicy.isOverPicture(CGPoint(x: -10, y: 600), in: view, videoSize: video, scalingMode: mode))
            XCTAssertFalse(MacPointerPolicy.isOverPicture(CGPoint(x: 1930, y: 600), in: view, videoSize: video, scalingMode: mode))
            XCTAssertFalse(MacPointerPolicy.isOverPicture(CGPoint(x: 960, y: -10), in: view, videoSize: video, scalingMode: mode))
            XCTAssertFalse(MacPointerPolicy.isOverPicture(CGPoint(x: 960, y: 1210), in: view, videoSize: video, scalingMode: mode))
        }
    }
}
