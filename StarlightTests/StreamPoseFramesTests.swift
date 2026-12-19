import XCTest
@testable import Starlight

final class StreamPoseFramesTests: XCTestCase {
    private let rail = StreamRailMetrics.width

    private func inputs(size: CGSize, fold: StreamFold?) -> StreamPoseInputs {
        StreamPoseInputs(size: size, fold: fold)
    }

    func testOverlayKeepsVideoBesideRailWithControlsOnTop() {
        let size = CGSize(width: 678, height: 466)
        let frames = StreamPoseResolver.frames(for: .overlay, inputs: inputs(size: size, fold: nil), hasRail: true)
        XCTAssertEqual(frames.video, CGRect(x: 0, y: 0, width: 678 - rail, height: 466))
        XCTAssertEqual(frames.controls, frames.video)
        XCTAssertEqual(frames.rail, CGRect(x: 678 - rail, y: 0, width: rail, height: 466))
    }

    func testOverlayVideoFillsWindowWithoutRail() {
        let size = CGSize(width: 678, height: 466)
        let frames = StreamPoseResolver.frames(for: .overlay, inputs: inputs(size: size, fold: nil), hasRail: false)
        XCTAssertEqual(frames.video, CGRect(origin: .zero, size: size))
        XCTAssertNil(frames.rail)
    }

    func testUprightSplitsAtFoldMidlineWithNoGapWhenFlat() {
        let size = CGSize(width: 669, height: 951)
        let fold = StreamFold(frame: CGRect(x: 0, y: 455, width: 669, height: 41), isActive: false)
        let frames = StreamPoseResolver.frames(for: .upright, inputs: inputs(size: size, fold: fold), hasRail: true)
        XCTAssertEqual(frames.video, CGRect(x: 0, y: 0, width: 669 - rail, height: 475.5))
        XCTAssertEqual(frames.rail, CGRect(x: 669 - rail, y: 0, width: rail, height: 475.5))
        XCTAssertEqual(frames.controls, CGRect(x: 0, y: 475.5, width: 669, height: 475.5))
    }

    func testLaptopLeavesFoldStripBetweenVideoAndControls() {
        let size = CGSize(width: 669, height: 951)
        let fold = StreamFold(frame: CGRect(x: 0, y: 455, width: 669, height: 41), isActive: true)
        let frames = StreamPoseResolver.frames(for: .laptop, inputs: inputs(size: size, fold: fold), hasRail: true)
        XCTAssertEqual(frames.video.maxY, 455)
        XCTAssertEqual(frames.controls.minY, 496)
        XCTAssertEqual(frames.controls.maxY, 951)
        XCTAssertEqual(frames.controls.width, 669)
        XCTAssertFalse(frames.video.intersects(frames.controls))
    }

    func testBookPutsVideoOnLeadingHalfAndControlsBesideRailOnTrailingHalf() {
        let size = CGSize(width: 951, height: 669)
        let fold = StreamFold(frame: CGRect(x: 455, y: 0, width: 41, height: 669), isActive: true)
        let frames = StreamPoseResolver.frames(for: .book, inputs: inputs(size: size, fold: fold), hasRail: true)
        XCTAssertEqual(frames.video, CGRect(x: 0, y: 0, width: 455, height: 669))
        XCTAssertEqual(frames.controls, CGRect(x: 496, y: 0, width: 455 - rail, height: 669))
        XCTAssertEqual(frames.rail, CGRect(x: 951 - rail, y: 0, width: rail, height: 669))
        XCTAssertFalse(frames.video.intersects(fold.frame))
        XCTAssertFalse(frames.controls.intersects(fold.frame))
    }

    func testTentFillsWindowAndLeavesRailToOverlayIt() {
        let size = CGSize(width: 678, height: 466)
        let frames = StreamPoseResolver.frames(for: .tent, inputs: inputs(size: size, fold: nil), hasRail: true)
        XCTAssertEqual(frames.video, CGRect(origin: .zero, size: size))
        XCTAssertEqual(frames.controls, frames.video)
        XCTAssertEqual(frames.rail, CGRect(x: 678 - rail, y: 0, width: rail, height: 466))
    }

    func testPoseWithoutFoldFallsBackToWindowMidline() {
        let size = CGSize(width: 669, height: 951)
        let frames = StreamPoseResolver.frames(for: .upright, inputs: inputs(size: size, fold: nil), hasRail: false)
        XCTAssertEqual(frames.video, CGRect(x: 0, y: 0, width: 669, height: 475.5))
        XCTAssertEqual(frames.controls, CGRect(x: 0, y: 475.5, width: 669, height: 475.5))
    }
}
