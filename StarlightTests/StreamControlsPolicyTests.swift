import XCTest
@testable import Starlight

final class StreamControlsPolicyTests: XCTestCase {
    private func level(
        _ pose: StreamPose,
        _ setting: OnScreenControlsLevel,
        streaming: Bool = true,
        controllers: Int = 0,
        revealed: Bool = false
    ) -> OnScreenControlsLevel? {
        StreamControlsPolicy.gamepadLevel(
            pose: pose,
            setting: setting,
            streaming: streaming,
            controllerCount: controllers,
            overlayRevealed: revealed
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

    func testTentHidesTheGamepadUntilTouched() {
        XCTAssertNil(level(.tent, .full))
        XCTAssertNil(level(.tent, .auto, controllers: 1, revealed: true))
        XCTAssertEqual(level(.tent, .full, revealed: true), .full)
        XCTAssertEqual(level(.tent, .auto, revealed: true), .auto)
        XCTAssertNil(level(.tent, .off, revealed: true))
        XCTAssertNil(level(.tent, .full, streaming: false, revealed: true))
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
}
