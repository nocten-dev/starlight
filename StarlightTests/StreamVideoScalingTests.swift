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
                XCTAssertEqual(StreamVideoScaling.effective(pose: pose, setting: setting), setting)
            }
        }
    }
}
