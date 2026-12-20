import XCTest
@testable import Starlight

final class StreamControlsPolicyTests: XCTestCase {
    private func level(
        _ pose: StreamPose,
        _ setting: OnScreenControlsLevel,
        streaming: Bool = true,
        controllers: Int = 0
    ) -> OnScreenControlsLevel? {
        StreamControlsPolicy.gamepadLevel(
            pose: pose,
            setting: setting,
            streaming: streaming,
            controllerCount: controllers
        )
    }

    func testOverlayFollowsTheSettingLikeBefore() {
        XCTAssertNil(level(.overlay, .off))
        XCTAssertEqual(level(.overlay, .auto), .auto)
        XCTAssertNil(level(.overlay, .auto, controllers: 1))
        XCTAssertEqual(level(.overlay, .simple, controllers: 1), .simple)
        XCTAssertEqual(level(.overlay, .full), .full)
    }

    func testNothingShowsUntilStreaming() {
        for pose in [StreamPose.overlay, .upright, .laptop, .book] {
            XCTAssertNil(level(pose, .full, streaming: false))
        }
    }

    func testPadPosesShowAGamepadWhenNoControllerIsConnected() {
        for pose in [StreamPose.upright, .laptop, .book] {
            XCTAssertEqual(level(pose, .off), .full)
            XCTAssertEqual(level(pose, .auto), .full)
            XCTAssertEqual(level(pose, .simple), .simple)
        }
    }

    func testPadPosesHideTheGamepadWhileAControllerIsConnected() {
        for pose in [StreamPose.upright, .laptop, .book] {
            for setting in OnScreenControlsLevel.allCases {
                XCTAssertNil(level(pose, setting, controllers: 1))
                XCTAssertNil(level(pose, setting, controllers: 2))
            }
        }
    }

    func testTentNeverShowsAGamepad() {
        for setting in OnScreenControlsLevel.allCases {
            XCTAssertNil(level(.tent, setting))
            XCTAssertNil(level(.tent, setting, controllers: 1))
        }
    }

    func testTentRailOverlaysOnlyWhileRevealed() {
        typealias Policy = StreamControlsPolicy
        XCTAssertFalse(Policy.showsRail(pose: .tent, railState: .dimmed, overlayRevealed: false))
        XCTAssertTrue(Policy.showsRail(pose: .tent, railState: .visible, overlayRevealed: true))
        XCTAssertFalse(Policy.showsRail(pose: .tent, railState: .hidden, overlayRevealed: true))
        XCTAssertTrue(Policy.showsRail(pose: .laptop, railState: .dimmed, overlayRevealed: false))
        XCTAssertTrue(Policy.showsRail(pose: .overlay, railState: .visible, overlayRevealed: false))
        XCTAssertFalse(Policy.showsRail(pose: .overlay, railState: .hidden, overlayRevealed: false))
    }

    func testRailModeAlwaysAndOffOverridePoseVisibility() {
        typealias Policy = StreamControlsPolicy
        for pose in [StreamPose.overlay, .upright, .laptop, .book, .tent] {
            XCTAssertTrue(Policy.showsRail(pose: pose, mode: .always, railState: .visible, overlayRevealed: false))
            XCTAssertFalse(Policy.showsRail(pose: pose, mode: .off, railState: .visible, overlayRevealed: true))
            XCTAssertFalse(Policy.showsRail(pose: pose, mode: .off, railState: .hidden, overlayRevealed: true))
        }
    }

    func testMacNeverShowsOnScreenGamepad() {
        for pose in [StreamPose.overlay, .upright, .laptop, .book, .tent] {
            for setting in OnScreenControlsLevel.allCases {
                XCTAssertNil(
                    StreamControlsPolicy.gamepadLevel(
                        pose: pose,
                        setting: setting,
                        streaming: true,
                        controllerCount: 0,
                        isMac: true
                    )
                )
            }
        }
    }
}
