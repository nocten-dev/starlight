import CoreGraphics
import UIKit
import XCTest
@testable import Starlight

final class NativeTouchInputTests: XCTestCase {
    private let penTouchFlag = UInt32(LI_FF_PEN_TOUCH_EVENTS)

    func testTouchInputModeRoundTripsAndCycles() throws {
        XCTAssertEqual(TouchInputMode.allCases, [.trackpad, .direct, .touch])
        XCTAssertEqual(TouchInputMode.trackpad.nextMode, .direct)
        XCTAssertEqual(TouchInputMode.direct.nextMode, .touch)
        XCTAssertEqual(TouchInputMode.touch.nextMode, .trackpad)

        for mode in TouchInputMode.allCases {
            let data = try JSONEncoder().encode(mode)
            let decoded = try JSONDecoder().decode(TouchInputMode.self, from: data)
            XCTAssertEqual(decoded, mode)
        }

        // Existing saved settings decode cleanly.
        XCTAssertEqual(try JSONDecoder().decode(TouchInputMode.self, from: Data(#""trackpad""#.utf8)), .trackpad)
        XCTAssertEqual(try JSONDecoder().decode(TouchInputMode.self, from: Data(#""direct""#.utf8)), .direct)
    }

    func testRouteFollowsModeFlagSurfaceAndCaptureState() {
        XCTAssertEqual(
            NativeTouchPolicy.route(mode: .trackpad, featureFlags: penTouchFlag, isPictureSurface: true, pointerMode: .relative),
            .trackpad
        )
        XCTAssertEqual(
            NativeTouchPolicy.route(mode: .direct, featureFlags: penTouchFlag, isPictureSurface: true, pointerMode: .relative),
            .direct
        )
        XCTAssertEqual(
            NativeTouchPolicy.route(mode: .touch, featureFlags: penTouchFlag, isPictureSurface: true, pointerMode: .relative),
            .nativeTouch
        )
        XCTAssertEqual(
            NativeTouchPolicy.route(mode: .touch, featureFlags: penTouchFlag, isPictureSurface: true, pointerMode: .absolute),
            .nativeTouch
        )
        // Without the Sunshine flag, touch mode falls back to direct.
        XCTAssertEqual(
            NativeTouchPolicy.route(mode: .touch, featureFlags: 0, isPictureSurface: true, pointerMode: .relative),
            .direct
        )
        // Capture release drops native touch so nothing leaks to the host.
        XCTAssertEqual(
            NativeTouchPolicy.route(mode: .touch, featureFlags: penTouchFlag, isPictureSurface: true, pointerMode: .released),
            .dropped
        )
        // Non-picture surfaces (such as the Duo trackpad deck) never route to native touch.
        XCTAssertEqual(
            NativeTouchPolicy.route(mode: .touch, featureFlags: penTouchFlag, isPictureSurface: false, pointerMode: .relative),
            .trackpad
        )
    }

    func testPointerTrackerAssignsStableIDsReusesFreedSlotsAndCancelsAll() {
        var tracker = TouchPointerTracker<String>()
        XCTAssertTrue(tracker.isEmpty)

        let idA = tracker.begin("finger-a")
        let idB = tracker.begin("finger-b")
        let idC = tracker.begin("finger-c")
        XCTAssertEqual([idA, idB, idC], [1, 2, 3])
        XCTAssertEqual(tracker.begin("finger-b"), idB)
        XCTAssertEqual(tracker.pointerID(for: "finger-a"), 1)
        XCTAssertEqual(tracker.activeCount, 3)

        // Lifting finger B frees slot 2 without disturbing fingers A and C.
        XCTAssertEqual(tracker.end("finger-b"), 2)
        XCTAssertNil(tracker.pointerID(for: "finger-b"))
        XCTAssertEqual(tracker.pointerID(for: "finger-a"), 1)
        XCTAssertEqual(tracker.pointerID(for: "finger-c"), 3)

        // Next finger reuses the lowest free slot (2).
        XCTAssertEqual(tracker.begin("finger-d"), 2)
        XCTAssertEqual(tracker.activeCount, 3)

        // Cancelling all returns every open pointer ID and leaves the tracker empty.
        let cancelled = tracker.cancelAll()
        XCTAssertEqual(cancelled, [1, 2, 3])
        XCTAssertTrue(tracker.isEmpty)
        XCTAssertEqual(tracker.cancelAll(), [])
    }

    func testEventMapperNormalizesClampsAndMapsPressureAndContactArea() throws {
        // 16:9 video fit inside a 1000x800 view: drawn rect is (0, 118.75, 1000, 562.5).
        let viewSize = CGSize(width: 1000, height: 800)
        let videoSize = CGSize(width: 1920, height: 1080)

        let center = try XCTUnwrap(NativeTouchEventMapper.sample(
            phase: .began,
            pointerId: 1,
            point: CGPoint(x: 500, y: 400),
            in: viewSize,
            videoSize: videoSize,
            scalingMode: .fit,
            force: 2.0,
            maximumPossibleForce: 4.0,
            majorRadius: 25
        ))
        XCTAssertEqual(center.eventType, NativeTouchEventMapper.down)
        XCTAssertEqual(center.pointerId, 1)
        XCTAssertEqual(center.x, 0.5, accuracy: 0.001)
        XCTAssertEqual(center.y, 0.5, accuracy: 0.001)
        XCTAssertEqual(center.pressure, 0.5, accuracy: 0.001)
        XCTAssertEqual(center.contactAreaMajor, 0.05, accuracy: 0.001)
        XCTAssertEqual(center.contactAreaMinor, 0.05, accuracy: 0.001)
        XCTAssertEqual(center.rotation, NativeTouchEventMapper.unknownRotation)

        // Touch in the top letterbox bar clamps to y = 0; missing force reports 0 (unknown).
        let topBar = try XCTUnwrap(NativeTouchEventMapper.sample(
            phase: .moved,
            pointerId: 2,
            point: CGPoint(x: 250, y: 10),
            in: viewSize,
            videoSize: videoSize,
            scalingMode: .fit,
            force: 0,
            maximumPossibleForce: 0,
            majorRadius: 0
        ))
        XCTAssertEqual(topBar.eventType, NativeTouchEventMapper.move)
        XCTAssertEqual(topBar.x, 0.25, accuracy: 0.001)
        XCTAssertEqual(topBar.y, 0, accuracy: 0.001)
        XCTAssertEqual(topBar.pressure, 0)
        XCTAssertEqual(topBar.contactAreaMajor, 0)
        XCTAssertEqual(topBar.contactAreaMinor, 0)

        // Lifting zeroes pressure and contact area.
        let lifted = try XCTUnwrap(NativeTouchEventMapper.sample(
            phase: .ended,
            pointerId: 1,
            point: CGPoint(x: 500, y: 400),
            in: viewSize,
            videoSize: videoSize,
            scalingMode: .fit,
            force: 3.0,
            maximumPossibleForce: 4.0,
            majorRadius: 25
        ))
        XCTAssertEqual(lifted.eventType, NativeTouchEventMapper.up)
        XCTAssertEqual(lifted.pressure, 0)
        XCTAssertEqual(lifted.contactAreaMajor, 0)
        XCTAssertEqual(lifted.contactAreaMinor, 0)

        let cancelled = NativeTouchEventMapper.cancelSample(pointerId: 7)
        XCTAssertEqual(cancelled.eventType, NativeTouchEventMapper.cancel)
        XCTAssertEqual(cancelled.pointerId, 7)
        XCTAssertEqual(cancelled.rotation, NativeTouchEventMapper.unknownRotation)
    }
}
