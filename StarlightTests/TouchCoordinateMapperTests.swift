import CoreGraphics
import XCTest
@testable import Starlight

final class TouchCoordinateMapperTests: XCTestCase {
    func testFitModeMapsLetterboxedVideoRectAndClampsBars() {
        let viewSize = CGSize(width: 1000, height: 1000)
        let videoSize = CGSize(width: 1920, height: 1080)

        // Video rendered rect in Fit: 1000 x 562.5, origin (0, 218.75)
        let topLeft = TouchCoordinateMapper.map(
            point: CGPoint(x: 0, y: 218.75),
            in: viewSize,
            videoSize: videoSize,
            scalingMode: .fit
        )
        XCTAssertEqual(topLeft, MappedTouchPosition(x: 0, y: 0, referenceWidth: 1920, referenceHeight: 1080))

        let center = TouchCoordinateMapper.map(
            point: CGPoint(x: 500, y: 500),
            in: viewSize,
            videoSize: videoSize,
            scalingMode: .fit
        )
        XCTAssertEqual(center, MappedTouchPosition(x: 960, y: 540, referenceWidth: 1920, referenceHeight: 1080))

        let bottomRight = TouchCoordinateMapper.map(
            point: CGPoint(x: 1000, y: 781.25),
            in: viewSize,
            videoSize: videoSize,
            scalingMode: .fit
        )
        XCTAssertEqual(bottomRight, MappedTouchPosition(x: 1920, y: 1080, referenceWidth: 1920, referenceHeight: 1080))

        // Touch in top letterbox bar clamps to y = 0.
        let topBar = TouchCoordinateMapper.map(
            point: CGPoint(x: 500, y: 20),
            in: viewSize,
            videoSize: videoSize,
            scalingMode: .fit
        )
        XCTAssertEqual(topBar, MappedTouchPosition(x: 960, y: 0, referenceWidth: 1920, referenceHeight: 1080))
    }

    func testFillModeAccountsForCroppedEdges() {
        let viewSize = CGSize(width: 1000, height: 1000)
        let videoSize = CGSize(width: 1920, height: 1080)

        // In Fill on 1:1 view, visible horizontal band of 1920x1080 is [420, 1500].
        let leftEdge = TouchCoordinateMapper.map(
            point: CGPoint(x: 0, y: 500),
            in: viewSize,
            videoSize: videoSize,
            scalingMode: .fill
        )
        XCTAssertEqual(leftEdge, MappedTouchPosition(x: 420, y: 540, referenceWidth: 1920, referenceHeight: 1080))

        let center = TouchCoordinateMapper.map(
            point: CGPoint(x: 500, y: 500),
            in: viewSize,
            videoSize: videoSize,
            scalingMode: .fill
        )
        XCTAssertEqual(center, MappedTouchPosition(x: 960, y: 540, referenceWidth: 1920, referenceHeight: 1080))

        let rightEdge = TouchCoordinateMapper.map(
            point: CGPoint(x: 1000, y: 500),
            in: viewSize,
            videoSize: videoSize,
            scalingMode: .fill
        )
        XCTAssertEqual(rightEdge, MappedTouchPosition(x: 1500, y: 540, referenceWidth: 1920, referenceHeight: 1080))
    }

    func testStretchModeMapsFullViewBoundsToVideoResolution() {
        let viewSize = CGSize(width: 1000, height: 1000)
        let videoSize = CGSize(width: 1920, height: 1080)

        let quarter = TouchCoordinateMapper.map(
            point: CGPoint(x: 250, y: 750),
            in: viewSize,
            videoSize: videoSize,
            scalingMode: .stretch
        )
        XCTAssertEqual(quarter, MappedTouchPosition(x: 480, y: 810, referenceWidth: 1920, referenceHeight: 1080))
    }
}
