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

    func testInnerPortraitUprightWith2752x1904PutsRailInShoulderGapNotOverVideo() throws {
        let size = CGSize(width: 669, height: 951)
        let fold = StreamFold(frame: CGRect(x: 0, y: 455, width: 669, height: 41), isActive: false)
        let frames = StreamPoseResolver.frames(
            for: .upright,
            inputs: inputs(size: size, fold: fold),
            hasRail: true,
            videoAspect: 2752.0 / 1904.0,
            hasShoulders: true
        )
        let railFrame = try XCTUnwrap(frames.rail)
        XCTAssertTrue(frames.railIsHorizontal)
        XCTAssertEqual(railFrame.size, StreamRailMetrics.horizontalSize)
        XCTAssertFalse(railFrame.intersects(frames.video))
        XCTAssertGreaterThanOrEqual(railFrame.minY, frames.video.maxY)
        XCTAssertEqual(frames.controls.minY, frames.video.maxY, accuracy: 0.001)

        let (left, right) = OnScreenControlsMetrics.portraitShoulderPairFrames(in: frames.controls)
        XCTAssertFalse(railFrame.intersects(left))
        XCTAssertFalse(railFrame.intersects(right))
        XCTAssertEqual(railFrame.midX, size.width / 2, accuracy: 0.001)
        XCTAssertEqual(railFrame.midY, left.midY, accuracy: 0.001)
    }

    func testOuterPortraitUprightWithPanelAspectCarvesStripFromControls() throws {
        let size = CGSize(width: 466, height: 678)
        let aspect: CGFloat = 2032.0 / 1392.0
        let frames = StreamPoseResolver.frames(
            for: .upright,
            inputs: inputs(size: size, fold: nil),
            hasRail: true,
            videoAspect: aspect,
            hasShoulders: true
        )
        let railFrame = try XCTUnwrap(frames.rail)
        let withoutRail = StreamPoseResolver.frames(
            for: .upright,
            inputs: inputs(size: size, fold: nil),
            hasRail: false,
            videoAspect: aspect,
            hasShoulders: true
        )
        XCTAssertTrue(frames.railIsHorizontal)
        XCTAssertEqual(frames.video, withoutRail.video)
        XCTAssertFalse(railFrame.intersects(frames.video))
        XCTAssertFalse(railFrame.intersects(frames.controls))
        let expectedStrip = StreamRailMetrics.horizontalSize.height + 2 * StreamPoseResolver.railStripMargin
        XCTAssertEqual(frames.controls.minY, frames.video.maxY + expectedStrip, accuracy: 0.001)
        XCTAssertEqual(railFrame.midY, frames.video.maxY + expectedStrip / 2, accuracy: 0.001)
    }

    func testSimpleDeckWithoutShouldersPlacesRailAtTopOfControls() throws {
        let size = CGSize(width: 466, height: 678)
        let frames = StreamPoseResolver.frames(
            for: .upright,
            inputs: inputs(size: size, fold: nil),
            hasRail: true,
            videoAspect: 2032.0 / 1392.0,
            hasShoulders: false
        )
        let railFrame = try XCTUnwrap(frames.rail)
        XCTAssertTrue(frames.railIsHorizontal)
        XCTAssertFalse(railFrame.intersects(frames.video))
        XCTAssertEqual(frames.controls.minY, frames.video.maxY, accuracy: 0.001)
        XCTAssertEqual(railFrame.minY, frames.controls.minY + StreamPoseResolver.railStripMargin, accuracy: 0.001)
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

    func testBookPinsTheVideoToTheTopAcrossTheFoldBetweenTwoPadColumns() {
        let size = CGSize(width: 951, height: 669)
        let fold = StreamFold(frame: CGRect(x: 455, y: 0, width: 41, height: 669), isActive: true)
        let frames = StreamPoseResolver.frames(for: .book, inputs: inputs(size: size, fold: fold), hasRail: false)
        let column = StreamBookMetrics.columnWidth(forWidth: 951)
        XCTAssertEqual(frames.video.width, 951 - 2 * column, accuracy: 0.001)
        XCTAssertEqual(frames.video.midX, 475.5, accuracy: 0.001)
        XCTAssertEqual(frames.video.width / frames.video.height, 16.0 / 9.0, accuracy: 0.001)
        XCTAssertEqual(frames.video.minY, 0, accuracy: 0.001)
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

    func testBookShrinksVideoToOpenRailStripWhenVideoIsTooTall() throws {
        let size = CGSize(width: 951, height: 669)
        let hinge = StreamFold(frame: CGRect(x: 455, y: 0, width: 41, height: size.height), isActive: true)
        let frames = StreamPoseResolver.frames(for: .book, inputs: inputs(size: size, fold: hinge), hasRail: true, videoAspect: 1.0)
        let without = StreamPoseResolver.frames(for: .book, inputs: inputs(size: size, fold: hinge), hasRail: false, videoAspect: 1.0)
        let railFrame = try XCTUnwrap(frames.rail)
        XCTAssertTrue(frames.railIsHorizontal)
        XCTAssertLessThan(frames.video.height, without.video.height)
        XCTAssertFalse(railFrame.intersects(frames.video))
        XCTAssertFalse(railFrame.intersects(hinge.frame))
        XCTAssertGreaterThanOrEqual(railFrame.minY, frames.video.maxY)
        XCTAssertGreaterThanOrEqual(railFrame.minX, hinge.frame.maxX)
        let column = StreamBookMetrics.columnWidth(forWidth: size.width)
        XCTAssertLessThanOrEqual(railFrame.maxX, size.width - column)
    }

    func testBookNeverFloatsOverTheVideoOnNarrowerWindows() throws {
        let size = CGSize(width: 700, height: 500)
        let hinge = StreamFold(frame: CGRect(x: size.width / 2 - 20, y: 0, width: 41, height: size.height), isActive: true)
        let frames = StreamPoseResolver.frames(for: .book, inputs: inputs(size: size, fold: hinge), hasRail: true)
        let railFrame = try XCTUnwrap(frames.rail)
        XCTAssertTrue(frames.railIsHorizontal)
        XCTAssertFalse(railFrame.intersects(frames.video))
        XCTAssertFalse(railFrame.intersects(hinge.frame))
        XCTAssertGreaterThanOrEqual(railFrame.minY, frames.video.maxY)
        XCTAssertTrue(CGRect(origin: .zero, size: size).insetBy(dx: -0.001, dy: -0.001).contains(railFrame))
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

    func testGridOverPosesDeviceSizesAndAspectsNeverCoversVideoInUprightLaptopOrBook() {
        let sizes = [
            CGSize(width: 466, height: 678),
            CGSize(width: 678, height: 466),
            CGSize(width: 669, height: 951),
            CGSize(width: 951, height: 669),
            CGSize(width: 393, height: 852),
            CGSize(width: 852, height: 393),
            CGSize(width: 834, height: 1194),
            CGSize(width: 1194, height: 834)
        ]
        let aspects: [CGFloat] = [
            16.0 / 9.0,
            16.0 / 10.0,
            4.0 / 3.0,
            21.0 / 9.0,
            2752.0 / 1904.0,
            2032.0 / 1392.0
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
                for aspect in aspects {
                    for fold in folds {
                        for hasShoulders in [true, false] {
                            for hasRail in [true, false] {
                                let frames = StreamPoseResolver.frames(
                                    for: pose,
                                    inputs: inputs(size: size, fold: fold),
                                    hasRail: hasRail,
                                    videoAspect: aspect,
                                    hasShoulders: hasShoulders
                                )
                                let context = "\(pose) \(size) aspect=\(aspect) fold=\(String(describing: fold)) shoulders=\(hasShoulders) rail=\(hasRail)"
                                XCTAssertTrue(bounds.contains(frames.video), "video \(frames.video) outside \(context)")
                                XCTAssertTrue(bounds.contains(frames.controls), "controls \(frames.controls) outside \(context)")

                                guard let railFrame = frames.rail else { continue }
                                XCTAssertTrue(bounds.contains(railFrame), "rail \(railFrame) outside \(context)")

                                if pose != .tent {
                                    XCTAssertFalse(railFrame.intersects(frames.video), "rail covers video in \(context)")
                                }

                                if (pose == .upright || pose == .laptop), hasShoulders, railFrame.intersects(frames.controls) {
                                    let (left, right) = OnScreenControlsMetrics.portraitShoulderPairFrames(in: frames.controls)
                                    XCTAssertFalse(railFrame.intersects(left), "rail covers left shoulders in \(context)")
                                    XCTAssertFalse(railFrame.intersects(right), "rail covers right shoulders in \(context)")
                                }

                                if pose == .book, let fold, fold.axis == .vertical,
                                   size.width - fold.frame.maxX >= StreamRailMetrics.horizontalSize.width {
                                    XCTAssertFalse(railFrame.intersects(fold.frame), "rail on hinge in \(context)")
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
