import CoreGraphics
import XCTest
@testable import Starlight

final class StreamPointerPositionTests: XCTestCase {
    private let video = CGSize(width: 1920, height: 1080)

    private func position(_ x: CGFloat, _ y: CGFloat, in view: CGSize, scaling: VideoScalingMode = .fit, mode: StreamPointerMode = .absolute) -> MappedTouchPosition? {
        StreamPointerPolicy.position(of: CGPoint(x: x, y: y), in: view, videoSize: video, scalingMode: scaling, mode: mode)
    }

    private func pixel(_ x: Int16, _ y: Int16) -> MappedTouchPosition {
        MappedTouchPosition(x: x, y: y, referenceWidth: 1920, referenceHeight: 1080)
    }

    func testLetterboxedPictureStartsBelowTheBar() {
        let view = CGSize(width: 1920, height: 1200)
        let rect = TouchCoordinateMapper.drawnVideoRect(in: view, videoSize: video, scalingMode: .fit)
        XCTAssertEqual(rect, CGRect(x: 0, y: 60, width: 1920, height: 1080))
        XCTAssertEqual(position(0, 60, in: view), pixel(0, 0))
        XCTAssertEqual(position(960, 600, in: view), pixel(960, 540))
        XCTAssertEqual(position(1920, 1140, in: view), pixel(1920, 1080))
    }

    func testPillarboxedPictureStartsInsideTheSideBars() {
        let view = CGSize(width: 2000, height: 1080)
        let rect = TouchCoordinateMapper.drawnVideoRect(in: view, videoSize: video, scalingMode: .fit)
        XCTAssertEqual(rect, CGRect(x: 40, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(position(40, 0, in: view), pixel(0, 0))
        XCTAssertEqual(position(1000, 540, in: view), pixel(960, 540))
        XCTAssertEqual(position(1960, 1080, in: view), pixel(1920, 1080))
    }

    func testAScaledPictureMapsBackToStreamPixels() {
        // half size, so the 16:9 picture is 960x540 with a 30pt bar above and below
        let view = CGSize(width: 960, height: 600)
        XCTAssertEqual(position(480, 300, in: view), pixel(960, 540))
        XCTAssertEqual(position(240, 165, in: view), pixel(480, 270))
    }

    func testThePointerOnABarLandsOnTheNearestEdgeOfThePicture() {
        let letterbox = CGSize(width: 1920, height: 1200)
        XCTAssertEqual(position(100, 20, in: letterbox), pixel(100, 0))
        XCTAssertEqual(position(100, 1190, in: letterbox), pixel(100, 1080))

        let pillarbox = CGSize(width: 2000, height: 1080)
        XCTAssertEqual(position(10, 540, in: pillarbox), pixel(0, 540))
        XCTAssertEqual(position(1990, 540, in: pillarbox), pixel(1920, 540))
    }

    func testAPointerPastTheViewIsClampedToo() {
        let view = CGSize(width: 1920, height: 1200)
        XCTAssertEqual(position(-50, -50, in: view), pixel(0, 0))
        XCTAssertEqual(position(5000, 5000, in: view), pixel(1920, 1080))
    }

    func testFillCropsTheSidesAndStillClamps() {
        let view = CGSize(width: 1000, height: 1000)
        let rect = TouchCoordinateMapper.drawnVideoRect(in: view, videoSize: video, scalingMode: .fill)
        XCTAssertEqual(rect.height, 1000, accuracy: 0.001)
        XCTAssertEqual(rect.midX, 500, accuracy: 0.001)
        XCTAssertLessThan(rect.minX, 0)
        XCTAssertEqual(position(0, 500, in: view, scaling: .fill), pixel(420, 540))
        XCTAssertEqual(position(1000, 1000, in: view, scaling: .fill), pixel(1500, 1080))
    }

    func testStretchUsesTheWholeView() {
        let view = CGSize(width: 960, height: 1080)
        XCTAssertEqual(TouchCoordinateMapper.drawnVideoRect(in: view, videoSize: video, scalingMode: .stretch), CGRect(origin: .zero, size: view))
        XCTAssertEqual(position(480, 540, in: view, scaling: .stretch), pixel(960, 540))
    }

    func testNothingIsSentUnlessThePointerIsAbsolute() {
        let view = CGSize(width: 1920, height: 1200)
        XCTAssertNil(position(960, 600, in: view, mode: .released))
        XCTAssertNil(position(960, 600, in: view, mode: .relative))
    }

    func testBeforeTheFirstFrameThePositionIsInViewPoints() {
        let view = CGSize(width: 1000, height: 500)
        let mapped = StreamPointerPolicy.position(of: CGPoint(x: 250, y: 125), in: view, videoSize: .zero, scalingMode: .fit, mode: .absolute)
        XCTAssertEqual(mapped, MappedTouchPosition(x: 250, y: 125, referenceWidth: 1000, referenceHeight: 500))
    }
}
