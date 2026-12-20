import XCTest
@testable import Starlight

final class StreamVideoScalingTests: XCTestCase {
    func testSplitPosesAlwaysFitSoTheHingeNeverCropsThePicture() {
        for pose in [StreamPose.upright, .laptop, .book] {
            for setting in VideoScalingMode.allCases {
                XCTAssertEqual(StreamVideoScaling.effective(pose: pose, setting: setting), .fit)
            }
        }
    }

    func testOverlayAndTentKeepTheUsersScalingSetting() {
        for pose in [StreamPose.overlay, .tent] {
            for setting in VideoScalingMode.allCases {
                XCTAssertEqual(StreamVideoScaling.effective(pose: pose, setting: setting, isMac: false), setting)
            }
        }
    }

    func testMacAlwaysFitsVideoToPreserveWindowAspect() {
        for pose in [StreamPose.overlay, .upright, .laptop, .book, .tent] {
            for setting in VideoScalingMode.allCases {
                XCTAssertEqual(StreamVideoScaling.effective(pose: pose, setting: setting, isMac: true), .fit)
            }
        }
    }
}
