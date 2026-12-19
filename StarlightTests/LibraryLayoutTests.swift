import XCTest
@testable import Starlight

final class LibraryLayoutTests: XCTestCase {
    func testLaptopKeepsTheLibraryOnTheRaisedHalf() {
        let size = CGSize(width: 669, height: 951)
        let fold = StreamFold(frame: CGRect(x: 0, y: 465, width: 669, height: 21), isActive: true)
        let inputs = StreamPoseInputs(size: size, hingeStatus: .partiallyOpen, hingeAngle: 1.8, fold: fold)
        XCTAssertEqual(StreamPoseResolver.resolve(inputs), .laptop)
        let expected = StreamPoseResolver.horizontalHalves(bounds: CGRect(origin: .zero, size: size), fold: fold).top.height
        XCTAssertEqual(LibraryPoseLayout.contentHeight(pose: .laptop, inputs: inputs), expected)
        XCTAssertLessThan(expected, size.height / 2)
    }

    func testEveryOtherPoseUsesTheWholeWindow() {
        let size = CGSize(width: 669, height: 951)
        let inputs = StreamPoseInputs(size: size)
        for pose in [StreamPose.overlay, .upright, .book, .tent] {
            XCTAssertEqual(LibraryPoseLayout.contentHeight(pose: pose, inputs: inputs), 951)
        }
    }
}
