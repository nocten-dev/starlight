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
        XCTAssertEqual(frames.video, CGRect(x: 0, y: 0, width: 669, height: 669.0 * 9.0 / 16.0))
        XCTAssertEqual(frames.controls.minY, 475.5)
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
        XCTAssertLessThanOrEqual(frames.rail?.maxY ?? 0, 455)
    }

    func testRailGoesBelowTheVideoWhenTheStripIsTallEnough() throws {
        let size = CGSize(width: 669, height: 951)
        let fold = StreamFold(frame: CGRect(x: 0, y: 455, width: 669, height: 41), isActive: false)
        let frames = StreamPoseResolver.frames(for: .upright, inputs: inputs(size: size, fold: fold), hasRail: true)
        let railFrame = try XCTUnwrap(frames.rail)
        XCTAssertTrue(frames.railIsHorizontal)
        XCTAssertEqual(railFrame.size, StreamRailMetrics.horizontalSize)
        XCTAssertEqual(railFrame.midX, size.width / 2, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(railFrame.minY, frames.video.maxY)
        XCTAssertLessThanOrEqual(railFrame.maxY, frames.controls.minY)
        XCTAssertFalse(railFrame.intersects(frames.video))
        XCTAssertFalse(railFrame.intersects(frames.controls))
        let above = railFrame.minY - frames.video.maxY
        let below = frames.controls.minY - railFrame.maxY
        XCTAssertEqual(above, below, accuracy: 0.001)
    }

    func testRailStaysOnTheSideWhenTheStripIsTooSmall() throws {
        let size = CGSize(width: 669, height: 951)
        let fold = StreamFold(frame: CGRect(x: 0, y: 455, width: 669, height: 41), isActive: false)
        let tall = StreamPoseResolver.frames(for: .upright, inputs: inputs(size: size, fold: fold), hasRail: true, videoAspect: 1.6)
        let railFrame = try XCTUnwrap(tall.rail)
        XCTAssertFalse(tall.railIsHorizontal)
        XCTAssertEqual(railFrame.width, rail)
        XCTAssertEqual(railFrame.maxX, tall.video.maxX)
    }

    func testStripDecisionFollowsTheVideoRectAndRegionNotThePose() {
        let region = CGRect(x: 0, y: 0, width: 669, height: 475)
        let needed = StreamRailMetrics.horizontalSize.height + 2 * StreamPoseResolver.railStripMargin
        let exact = CGRect(x: 0, y: 0, width: 669, height: region.height - needed)
        let tooTall = CGRect(x: 0, y: 0, width: 669, height: region.height - needed + 1)
        XCTAssertTrue(StreamPoseResolver.railFitsBelow(video: exact, region: region))
        XCTAssertFalse(StreamPoseResolver.railFitsBelow(video: tooTall, region: region))
        XCTAssertFalse(StreamPoseResolver.railFitsBelow(video: CGRect(x: 0, y: 0, width: 200, height: 100), region: CGRect(x: 0, y: 0, width: 200, height: 400)))
    }

    func testRailWithNoStripKeepsTheFloatingSideRail() {
        let size = CGSize(width: 678, height: 466)
        for pose in [StreamPose.overlay, .tent] {
            let frames = StreamPoseResolver.frames(for: pose, inputs: inputs(size: size, fold: nil), hasRail: true)
            XCTAssertFalse(frames.railIsHorizontal, "\(pose)")
        }
    }

    func testBookRailNeverSitsOnTheHinge() throws {
        let size = CGSize(width: 951, height: 669)
        let hinge = StreamFold(frame: CGRect(x: size.width / 2 - 20, y: 0, width: 41, height: size.height), isActive: true)
        let withHinge = StreamPoseResolver.frames(for: .book, inputs: inputs(size: size, fold: hinge), hasRail: true)
        let moved = try XCTUnwrap(withHinge.rail)
        XCTAssertTrue(withHinge.railIsHorizontal)
        XCTAssertFalse(moved.intersects(hinge.frame))
        XCTAssertFalse(moved.intersects(withHinge.video))
        XCTAssertGreaterThanOrEqual(moved.minY, withHinge.video.maxY)
        let area = size.width - StreamBookMetrics.columnWidth(forWidth: size.width)
        XCTAssertEqual(moved.midX, (hinge.frame.maxX + area) / 2, accuracy: 0.001)
        let flat = StreamPoseResolver.frames(for: .book, inputs: inputs(size: size, fold: nil), hasRail: true)
        XCTAssertTrue(flat.railIsHorizontal)
        XCTAssertFalse(try XCTUnwrap(flat.rail).intersects(flat.video))
    }

    func testBookOnTheDuoKeepsTheRailUnderTheVideoOnTheRightPageForBothAspects() throws {
        let size = CGSize(width: 951, height: 669)
        let hinge = StreamFold(frame: CGRect(x: 455, y: 0, width: 41, height: size.height), isActive: true)
        let column = StreamBookMetrics.columnWidth(forWidth: size.width)
        XCTAssertEqual(column, 176, accuracy: 0.1)
        for aspect in [CGFloat(16.0 / 9.0), CGFloat(4.0 / 3.0)] {
            let frames = StreamPoseResolver.frames(for: .book, inputs: inputs(size: size, fold: hinge), hasRail: true, videoAspect: aspect)
            let railFrame = try XCTUnwrap(frames.rail, "no rail at aspect \(aspect)")
            XCTAssertTrue(frames.railIsHorizontal, "rail floated at aspect \(aspect)")
            XCTAssertFalse(railFrame.intersects(hinge.frame), "rail on the hinge at aspect \(aspect)")
            XCTAssertFalse(railFrame.intersects(frames.video), "rail on the video at aspect \(aspect)")
            XCTAssertGreaterThanOrEqual(railFrame.minX, hinge.frame.maxX)
            XCTAssertLessThanOrEqual(railFrame.maxX, size.width - column)
            XCTAssertGreaterThanOrEqual(railFrame.minX, column)
        }
    }

    func testNoRailMeansNoRailFrameEvenWhenThereIsAStrip() {
        let size = CGSize(width: 669, height: 951)
        let frames = StreamPoseResolver.frames(for: .upright, inputs: inputs(size: size, fold: nil), hasRail: false)
        XCTAssertNil(frames.rail)
        XCTAssertFalse(frames.railIsHorizontal)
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

    func testBookCentersTheVideoAcrossTheFoldBetweenTwoPadColumns() {
        let size = CGSize(width: 951, height: 669)
        let fold = StreamFold(frame: CGRect(x: 455, y: 0, width: 41, height: 669), isActive: true)
        let frames = StreamPoseResolver.frames(for: .book, inputs: inputs(size: size, fold: fold), hasRail: false)
        let column = StreamBookMetrics.columnWidth(forWidth: 951)
        XCTAssertEqual(frames.video.width, 951 - 2 * column, accuracy: 0.001)
        XCTAssertEqual(frames.video.midX, 475.5, accuracy: 0.001)
        XCTAssertEqual(frames.video.width / frames.video.height, 16.0 / 9.0, accuracy: 0.001)
        XCTAssertEqual(frames.video.midY, 334.5, accuracy: 0.001)
        XCTAssertLessThan(frames.video.minX, fold.frame.minX)
        XCTAssertGreaterThan(frames.video.maxX, fold.frame.maxX)
        XCTAssertGreaterThanOrEqual(frames.video.minX, column)
        XCTAssertLessThanOrEqual(frames.video.maxX, 951 - column)
        XCTAssertEqual(frames.controls, CGRect(origin: .zero, size: size))
    }

    func testRailFloatingOverTheVideoNeverChangesTheVideoSize() {
        for pose in [StreamPose.upright, .laptop, .book] {
            let size = pose == .book ? CGSize(width: 951, height: 669) : CGSize(width: 669, height: 951)
            let with = StreamPoseResolver.frames(for: pose, inputs: inputs(size: size, fold: nil), hasRail: true)
            let without = StreamPoseResolver.frames(for: pose, inputs: inputs(size: size, fold: nil), hasRail: false)
            XCTAssertEqual(with.video, without.video, "\(pose)")
        }
    }

    func testBookFloatsTheRailOverTheVideoWhenTheRightPageIsTooNarrowForIt() throws {
        let size = CGSize(width: 700, height: 500)
        let hinge = StreamFold(frame: CGRect(x: size.width / 2 - 20, y: 0, width: 41, height: size.height), isActive: true)
        let frames = StreamPoseResolver.frames(for: .book, inputs: inputs(size: size, fold: hinge), hasRail: true)
        let column = StreamBookMetrics.columnWidth(forWidth: size.width)
        let railFrame = try XCTUnwrap(frames.rail)
        XCTAssertFalse(frames.railIsHorizontal)
        XCTAssertEqual(railFrame.maxX, frames.video.maxX)
        XCTAssertGreaterThanOrEqual(railFrame.minX, frames.video.minX)
        XCTAssertLessThanOrEqual(frames.video.maxX, size.width - column)
        XCTAssertGreaterThanOrEqual(frames.video.minX, column)
    }

    func testBookVideoIsSizedByHeightWhenThereIsRoom() {
        let size = CGSize(width: 1400, height: 400)
        let frames = StreamPoseResolver.frames(for: .book, inputs: inputs(size: size, fold: nil), hasRail: false)
        XCTAssertEqual(frames.video.height, 400, accuracy: 0.001)
        XCTAssertEqual(frames.video.midX, 700, accuracy: 0.001)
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
                            if frames.railIsHorizontal {
                                XCTAssertFalse(railFrame.intersects(frames.video), "rail on the video in \(context)")
                                if let fold, fold.axis == .vertical {
                                    XCTAssertFalse(railFrame.intersects(fold.frame), "rail on the hinge in \(context)")
                                }
                                XCTAssertFalse(railFrame.intersects(frames.controls) && pose != .book, "rail covers controls in \(context)")
                            } else if pose == .book {
                                XCTAssertTrue(frames.video.insetBy(dx: -0.001, dy: -0.001).contains(CGPoint(x: railFrame.midX, y: railFrame.midY)), "rail off the video in \(context)")
                            } else {
                                XCTAssertFalse(railFrame.intersects(frames.controls), "rail covers controls in \(context)")
                            }
                        }
                    }
                }
            }
        }
    }
}
