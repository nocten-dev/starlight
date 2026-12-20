import XCTest
@testable import Starlight

final class StreamPoseTests: XCTestCase {
    private let innerPortrait = CGSize(width: 669, height: 951)
    private let innerLandscape = CGSize(width: 951, height: 669)
    private let outerPortrait = CGSize(width: 466, height: 678)
    private let outerLandscape = CGSize(width: 678, height: 466)

    private func horizontalFold(active: Bool) -> StreamFold {
        StreamFold(frame: CGRect(x: 0, y: 455, width: 669, height: 41), isActive: active)
    }

    private func verticalFold(active: Bool) -> StreamFold {
        StreamFold(frame: CGRect(x: 455, y: 0, width: 41, height: 669), isActive: active)
    }

    func testFoldAxisFollowsRegionShape() {
        XCTAssertEqual(horizontalFold(active: true).axis, .horizontal)
        XCTAssertEqual(verticalFold(active: true).axis, .vertical)
    }

    func testFlatInnerPortraitIsUpright() {
        let inputs = StreamPoseInputs(
            size: innerPortrait,
            hingeStatus: .fullyOpen,
            hingeAngle: .pi,
            fold: horizontalFold(active: false)
        )
        XCTAssertEqual(StreamPoseResolver.resolve(inputs), .upright)
    }

    func testHalfFoldedInnerPortraitIsLaptop() {
        let inputs = StreamPoseInputs(
            size: innerPortrait,
            hingeStatus: .partiallyOpen,
            hingeAngle: 1.5,
            fold: horizontalFold(active: true)
        )
        XCTAssertEqual(StreamPoseResolver.resolve(inputs), .laptop)
    }

    func testHalfFoldedInnerLandscapeIsBook() {
        let inputs = StreamPoseInputs(
            size: innerLandscape,
            hingeStatus: .partiallyOpen,
            hingeAngle: 1.5,
            fold: verticalFold(active: true)
        )
        XCTAssertEqual(StreamPoseResolver.resolve(inputs), .book)
    }

    func testFlatInnerLandscapeKeepsOverlay() {
        let inputs = StreamPoseInputs(
            size: innerLandscape,
            hingeStatus: .fullyOpen,
            hingeAngle: .pi,
            fold: verticalFold(active: false)
        )
        XCTAssertEqual(StreamPoseResolver.resolve(inputs), .overlay)
    }

    func testPartiallyOpenButInactiveFoldIsStillFlat() {
        let inputs = StreamPoseInputs(
            size: innerPortrait,
            hingeStatus: .partiallyOpen,
            hingeAngle: 2.7,
            fold: horizontalFold(active: false)
        )
        XCTAssertEqual(StreamPoseResolver.resolve(inputs), .upright)
    }

    func testClosedOuterDisplayKeepsOverlay() {
        for size in [outerPortrait, outerLandscape] {
            let inputs = StreamPoseInputs(size: size, hingeStatus: .closed, hingeAngle: 0)
            XCTAssertEqual(StreamPoseResolver.resolve(inputs), .overlay)
        }
    }

    func testClosedWithAngleInLandscapeIsTent() {
        let inputs = StreamPoseInputs(size: outerLandscape, hingeStatus: .closed, hingeAngle: 0.6)
        XCTAssertEqual(StreamPoseResolver.resolve(inputs), .tent)
    }

    func testClosedWithAngleInPortraitIsNotTent() {
        let inputs = StreamPoseInputs(size: outerPortrait, hingeStatus: .closed, hingeAngle: 0.6)
        XCTAssertEqual(StreamPoseResolver.resolve(inputs), .overlay)
    }

    func testTentHysteresisHoldsBetweenThresholds() {
        let resting = StreamPoseInputs(size: outerLandscape, hingeStatus: .closed, hingeAngle: 0.15)
        XCTAssertEqual(StreamPoseResolver.resolve(resting, previous: .overlay), .overlay)
        XCTAssertEqual(StreamPoseResolver.resolve(resting, previous: .tent), .tent)

        let nearlyShut = StreamPoseInputs(size: outerLandscape, hingeStatus: .closed, hingeAngle: 0.05)
        XCTAssertEqual(StreamPoseResolver.resolve(nearlyShut, previous: .tent), .overlay)
    }

    func testNoFoldAndUnknownHingeKeepsOverlay() {
        for size in [outerPortrait, innerPortrait, innerLandscape] {
            XCTAssertEqual(StreamPoseResolver.resolve(StreamPoseInputs(size: size)), .overlay)
        }
    }

    func testFoldWithoutHingeUpdatesStillResolves() {
        let inputs = StreamPoseInputs(size: innerPortrait, fold: horizontalFold(active: true))
        XCTAssertEqual(StreamPoseResolver.resolve(inputs), .laptop)
    }

    func testStaleFoldFromPreviousOrientationIsIgnored() {
        let stale = StreamPoseInputs(
            size: innerLandscape,
            hingeStatus: .partiallyOpen,
            hingeAngle: 1.5,
            fold: horizontalFold(active: true)
        )
        XCTAssertEqual(StreamPoseResolver.resolve(stale), .overlay)
    }

    func testClosedStatusWinsOverLeftoverFold() {
        let inputs = StreamPoseInputs(
            size: outerPortrait,
            hingeStatus: .closed,
            hingeAngle: 0.7,
            fold: StreamFold(frame: CGRect(x: 0, y: 455, width: 669, height: 41), isActive: true)
        )
        XCTAssertEqual(StreamPoseResolver.resolve(inputs), .overlay)
    }

    func testEmptyWindowFallsBackToOverlay() {
        XCTAssertEqual(StreamPoseResolver.resolve(StreamPoseInputs(size: .zero)), .overlay)
    }

    func testStreamOrientationIsLandscapeOnlyUnlessWindowHasAFold() {
        XCTAssertEqual(StreamOrientationPolicy.mask(foldPresent: false), [.landscapeLeft, .landscapeRight])
        XCTAssertTrue(StreamOrientationPolicy.mask(foldPresent: true).contains(.portrait))
        XCTAssertTrue(StreamOrientationPolicy.mask(foldPresent: true).contains(.landscapeLeft))
    }

    func testFoldPresenceFollowsHingeOnceReportedAndRegionsBeforeThat() {
        let policy = StreamOrientationPolicy.self
        XCTAssertTrue(policy.foldPresent(hingeReported: false, hingeStatus: .unknown, regionPresent: true))
        XCTAssertFalse(policy.foldPresent(hingeReported: false, hingeStatus: .unknown, regionPresent: false))
        XCTAssertTrue(policy.foldPresent(hingeReported: true, hingeStatus: .partiallyOpen, regionPresent: false))
        XCTAssertTrue(policy.foldPresent(hingeReported: true, hingeStatus: .fullyOpen, regionPresent: false))
        XCTAssertFalse(policy.foldPresent(hingeReported: true, hingeStatus: .closed, regionPresent: true))
        XCTAssertFalse(policy.foldPresent(hingeReported: true, hingeStatus: .unknown, regionPresent: true))
    }

    func testPadAllowsAllOrientationsAndDoesNotLockStream() {
        XCTAssertEqual(StreamOrientationPolicy.unlockedMask(isPad: true), .all)
        XCTAssertEqual(StreamOrientationPolicy.streamMask(locked: true, isPad: true), .all)
        XCTAssertEqual(StreamOrientationPolicy.streamMask(locked: false, isPad: true), .all)
        XCTAssertEqual(StreamOrientationPolicy.unlockedMask(isPad: false), [.portrait, .landscapeLeft, .landscapeRight])
        XCTAssertEqual(StreamOrientationPolicy.streamMask(locked: true, isPad: false), [.landscapeLeft, .landscapeRight])
    }

    func testPadWindowSizesWithoutFoldResolveToOverlay() {
        let sizes = [
            CGSize(width: 834, height: 1210),
            CGSize(width: 1210, height: 834),
            CGSize(width: 520, height: 740)
        ]
        for size in sizes {
            XCTAssertEqual(StreamPoseResolver.resolve(StreamPoseInputs(size: size)), .overlay)
        }
    }
}
