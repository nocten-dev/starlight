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

    func testUprightPinsTheVideoToTheTopAndGivesTheDeckTheRest() {
        let size = CGSize(width: 669, height: 951)
        let fold = StreamFold(frame: CGRect(x: 0, y: 455, width: 669, height: 41), isActive: false)
        let frames = StreamPoseResolver.frames(for: .upright, inputs: inputs(size: size, fold: fold), hasRail: true)
        let width = 669 - rail
        XCTAssertEqual(frames.video, CGRect(x: 0, y: 0, width: width, height: width * 9.0 / 16.0))
        XCTAssertEqual(frames.rail?.minX, width)
        XCTAssertEqual(frames.rail?.minY, 0)
        XCTAssertGreaterThanOrEqual(frames.rail?.height ?? 0, StreamPoseResolver.minimumRailHeight)
        XCTAssertEqual(frames.controls.minY, max(frames.video.maxY, frames.rail?.maxY ?? 0))
        XCTAssertEqual(frames.controls.maxY, 951)
        XCTAssertEqual(frames.controls.width, 669)
    }

    func testUprightWithoutRailLetsTheDeckStartRightUnderTheVideo() {
        let size = CGSize(width: 669, height: 951)
        let frames = StreamPoseResolver.frames(for: .upright, inputs: inputs(size: size, fold: nil), hasRail: false)
        XCTAssertEqual(frames.video, CGRect(x: 0, y: 0, width: 669, height: 669.0 * 9.0 / 16.0))
        XCTAssertEqual(frames.controls.minY, frames.video.maxY)
    }

    func testLaptopPinsTheVideoToTheTopAndKeepsTheDeckOnTheFlatHalf() {
        let size = CGSize(width: 669, height: 951)
        let fold = StreamFold(frame: CGRect(x: 0, y: 455, width: 669, height: 41), isActive: true)
        let frames = StreamPoseResolver.frames(for: .laptop, inputs: inputs(size: size, fold: fold), hasRail: true)
        XCTAssertEqual(frames.video.minY, 0)
        XCTAssertLessThanOrEqual(frames.video.maxY, 455)
        XCTAssertEqual(frames.controls, CGRect(x: 0, y: 496, width: 669, height: 455))
        XCTAssertFalse(frames.video.intersects(frames.controls))
        XCTAssertEqual(frames.rail?.height, 455)
    }

    func testVideoAspectDecidesTheFittedSize() {
        let size = CGSize(width: 669, height: 951)
        let wide = StreamPoseResolver.frames(for: .laptop, inputs: inputs(size: size, fold: nil), hasRail: false, videoAspect: 21.0 / 9.0)
        XCTAssertEqual(wide.video.width, 669)
        XCTAssertEqual(wide.video.height, 669.0 * 9.0 / 21.0, accuracy: 0.001)
        let tall = StreamPoseResolver.frames(for: .laptop, inputs: inputs(size: size, fold: nil), hasRail: false, videoAspect: 0.5)
        XCTAssertEqual(tall.video.height, 475.5)
        XCTAssertEqual(tall.video.width, 237.75, accuracy: 0.001)
        XCTAssertEqual(tall.video.midX, 334.5, accuracy: 0.001)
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

    func testTentFillsWindowAndKeepsItsRailOffTheControlsFrame() {
        let size = CGSize(width: 678, height: 466)
        let frames = StreamPoseResolver.frames(for: .tent, inputs: inputs(size: size, fold: nil), hasRail: true)
        XCTAssertEqual(frames.video, CGRect(origin: .zero, size: size))
        XCTAssertEqual(frames.controls, CGRect(x: 0, y: 0, width: 678 - rail, height: 466))
        XCTAssertEqual(frames.rail, CGRect(x: 678 - rail, y: 0, width: rail, height: 466))
    }

    func testPoseWithoutFoldFallsBackToWindowMidline() {
        let size = CGSize(width: 669, height: 951)
        let frames = StreamPoseResolver.frames(for: .laptop, inputs: inputs(size: size, fold: nil), hasRail: false)
        XCTAssertEqual(frames.video.maxY, 669.0 * 9.0 / 16.0)
        XCTAssertEqual(frames.controls, CGRect(x: 0, y: 475.5, width: 669, height: 475.5))
    }

    func testEveryFrameStaysInsideTheWindowOnDuoSizes() {
        let sizes = [
            CGSize(width: 669, height: 951),
            CGSize(width: 951, height: 669),
            CGSize(width: 466, height: 678),
            CGSize(width: 678, height: 466)
        ]
        let poses: [StreamPose] = [.overlay, .upright, .laptop, .book, .tent]
        for size in sizes {
            let bounds = CGRect(origin: .zero, size: size).insetBy(dx: -0.001, dy: -0.001)
            let folds: [StreamFold?] = [
                nil,
                StreamFold(frame: CGRect(x: 0, y: size.height / 2 - 20, width: size.width, height: 41), isActive: true),
                StreamFold(frame: CGRect(x: 0, y: size.height / 2 - 20, width: size.width, height: 41), isActive: false),
                StreamFold(frame: CGRect(x: size.width / 2 - 20, y: 0, width: 41, height: size.height), isActive: true),
                StreamFold(frame: CGRect(x: size.width / 2 - 20, y: 0, width: 41, height: size.height), isActive: false)
            ]
            for pose in poses {
                for fold in folds {
                    for hasRail in [true, false] {
                        let frames = StreamPoseResolver.frames(for: pose, inputs: inputs(size: size, fold: fold), hasRail: hasRail)
                        let context = "\(pose) \(size) fold=\(String(describing: fold)) rail=\(hasRail)"
                        XCTAssertTrue(bounds.contains(frames.video), "video \(frames.video) outside \(context)")
                        XCTAssertTrue(bounds.contains(frames.controls), "controls \(frames.controls) outside \(context)")
                        if let railFrame = frames.rail {
                            XCTAssertTrue(bounds.contains(railFrame), "rail \(railFrame) outside \(context)")
                            XCTAssertFalse(railFrame.intersects(frames.controls), "rail covers controls in \(context)")
                        }
                    }
                }
            }
        }
    }
}
