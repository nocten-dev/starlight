import CoreGraphics
import UIKit
import XCTest
@testable import Starlight

final class PencilInputTests: XCTestCase {
    private let video = CGSize(width: 1920, height: 1080)

    func testTheHostGateIsTheSunshinePenBit() {
        XCTAssertFalse(PencilPolicy.hostTakesPen(featureFlags: 0))
        XCTAssertTrue(PencilPolicy.hostTakesPen(featureFlags: 0x01))
        XCTAssertFalse(PencilPolicy.hostTakesPen(featureFlags: 0x02))
        XCTAssertTrue(PencilPolicy.hostTakesPen(featureFlags: 0x03))
    }

    func testWithoutTheFlagThePencilStaysAFinger() {
        XCTAssertEqual(PencilPolicy.route(featureFlags: 0, pointerMode: .absolute), .finger)
        XCTAssertEqual(PencilPolicy.route(featureFlags: 0, pointerMode: .relative), .finger)
        XCTAssertEqual(PencilPolicy.route(featureFlags: 0, pointerMode: .released), .finger)
        XCTAssertEqual(PencilPolicy.route(featureFlags: 0x02, pointerMode: .absolute), .finger)
    }

    func testWithTheFlagThePencilIsAPenUntilInputIsReleased() {
        XCTAssertEqual(PencilPolicy.route(featureFlags: 0x01, pointerMode: .absolute), .pen)
        XCTAssertEqual(PencilPolicy.route(featureFlags: 0x01, pointerMode: .relative), .pen)
        XCTAssertEqual(PencilPolicy.route(featureFlags: 0x01, pointerMode: .released), .dropped)
    }

    func testOnlyAHoverOffTheGlassIsAPencilHover() {
        XCTAssertFalse(PencilPolicy.isPencilHover(zOffset: 0))
        XCTAssertTrue(PencilPolicy.isPencilHover(zOffset: 0.3))
        XCTAssertTrue(PencilPolicy.isPencilHover(zOffset: 1))
    }

    func testPressureIsForceOverTheMaximum() {
        XCTAssertEqual(PencilEventMapper.pressure(force: 2.0, maximumPossibleForce: 4.0), 0.5, accuracy: 0.0001)
        XCTAssertEqual(PencilEventMapper.pressure(force: 4.0, maximumPossibleForce: 4.0), 1)
        XCTAssertEqual(PencilEventMapper.pressure(force: 9.0, maximumPossibleForce: 4.0), 1)
    }

    func testATouchingTipNeverReportsZeroPressure() {
        XCTAssertEqual(PencilEventMapper.pressure(force: 0, maximumPossibleForce: 4.0), PencilEventMapper.lightestContactPressure)
        XCTAssertEqual(PencilEventMapper.pressure(force: -1, maximumPossibleForce: 4.0), PencilEventMapper.lightestContactPressure)
    }

    func testPressureIsUnknownWhenTheHardwareHasNoMaximum() {
        XCTAssertEqual(PencilEventMapper.pressure(force: 1, maximumPossibleForce: 0), 0)
        XCTAssertEqual(PencilEventMapper.pressure(force: .nan, maximumPossibleForce: 4), 0)
    }

    func testHoverDistanceKeepsTheZeroToOneRange() {
        XCTAssertEqual(PencilEventMapper.hoverDistance(zOffset: 0.25), 0.25, accuracy: 0.0001)
        XCTAssertEqual(PencilEventMapper.hoverDistance(zOffset: 3), 1)
        XCTAssertEqual(PencilEventMapper.hoverDistance(zOffset: -1), 0)
        XCTAssertEqual(PencilEventMapper.hoverDistance(zOffset: .infinity), 0)
    }

    func testTiltIsDegreesAwayFromUpright() {
        XCTAssertEqual(PencilEventMapper.tilt(altitudeAngle: .pi / 2), 0)
        XCTAssertEqual(PencilEventMapper.tilt(altitudeAngle: 0), 90)
        XCTAssertEqual(PencilEventMapper.tilt(altitudeAngle: .pi / 4), 45)
        XCTAssertEqual(PencilEventMapper.tilt(altitudeAngle: .pi / 6), 60)
    }

    func testTiltStaysInsideZeroToNinety() {
        XCTAssertEqual(PencilEventMapper.tilt(altitudeAngle: -0.5), 90)
        XCTAssertEqual(PencilEventMapper.tilt(altitudeAngle: .pi), 0)
        XCTAssertEqual(PencilEventMapper.tilt(altitudeAngle: .nan), PencilEventMapper.unknownTilt)
    }

    func testRotationZeroIsTowardTheTopOfTheScreen() {
        // uikit: the cap end along +x is 0 and clockwise grows, so the top of the screen is -pi/2
        XCTAssertEqual(PencilEventMapper.rotation(azimuthAngle: -.pi / 2), 0)
        XCTAssertEqual(PencilEventMapper.rotation(azimuthAngle: 0), 90)
        XCTAssertEqual(PencilEventMapper.rotation(azimuthAngle: .pi / 2), 180)
        XCTAssertEqual(PencilEventMapper.rotation(azimuthAngle: .pi), 270)
    }

    func testRotationWrapsIntoZeroTo359() {
        XCTAssertEqual(PencilEventMapper.rotation(azimuthAngle: -.pi), 270)
        XCTAssertEqual(PencilEventMapper.rotation(azimuthAngle: 3 * .pi / 2), 0)
        XCTAssertEqual(PencilEventMapper.rotation(azimuthAngle: 2 * .pi), 90)
        XCTAssertEqual(PencilEventMapper.rotation(azimuthAngle: .nan), PencilEventMapper.unknownRotation)
    }

    func testTouchPhasesBecomeHostEvents() {
        XCTAssertEqual(PencilEventMapper.eventType(for: .began), PencilEventMapper.down)
        XCTAssertEqual(PencilEventMapper.eventType(for: .moved), PencilEventMapper.move)
        XCTAssertEqual(PencilEventMapper.eventType(for: .ended), PencilEventMapper.up)
        XCTAssertEqual(PencilEventMapper.eventType(for: .cancelled), PencilEventMapper.cancel)
        XCTAssertNil(PencilEventMapper.eventType(for: .stationary))
    }

    func testThePenIsMappedOntoTheDrawnPicture() {
        let view = CGSize(width: 1920, height: 1200)
        // fit: a 60pt bar on top and bottom, the picture starts below it
        let corner = PencilEventMapper.normalizedPosition(of: CGPoint(x: 0, y: 60), in: view, videoSize: video, scalingMode: .fit)
        XCTAssertEqual(corner?.x, 0)
        XCTAssertEqual(corner?.y, 0)
        let middle = PencilEventMapper.normalizedPosition(of: CGPoint(x: 960, y: 600), in: view, videoSize: video, scalingMode: .fit)
        XCTAssertEqual(middle?.x, 0.5)
        XCTAssertEqual(middle?.y, 0.5)
    }

    func testAPointOnABarLandsOnThePictureEdge() {
        let view = CGSize(width: 1920, height: 1200)
        let onBar = PencilEventMapper.normalizedPosition(of: CGPoint(x: 100, y: 10), in: view, videoSize: video, scalingMode: .fit)
        XCTAssertEqual(onBar?.y, 0)
        let pastCrop = PencilEventMapper.normalizedPosition(of: CGPoint(x: -50, y: 1190), in: view, videoSize: video, scalingMode: .fit)
        XCTAssertEqual(pastCrop?.x, 0)
        XCTAssertEqual(pastCrop?.y, 1)
    }

    func testFillMapsOntoTheCroppedPicture() {
        // fill crops the sides of a 16:9 picture in a 4:3 view: the view's left edge is inside the picture
        let view = CGSize(width: 1000, height: 750)
        let left = PencilEventMapper.normalizedPosition(of: CGPoint(x: 0, y: 375), in: view, videoSize: video, scalingMode: .fill)
        XCTAssertEqual(left?.x ?? 0, 0.125, accuracy: 0.0001)
        XCTAssertEqual(left?.y, 0.5)
    }

    func testNoPositionWithoutAView() {
        XCTAssertNil(PencilEventMapper.normalizedPosition(of: .zero, in: .zero, videoSize: video, scalingMode: .fit))
    }

    func testAContactSampleCarriesPressureTiltAndRotation() {
        let sample = PencilEventMapper.contactSample(
            phase: .moved,
            point: CGPoint(x: 960, y: 540),
            in: CGSize(width: 1920, height: 1080),
            videoSize: video,
            scalingMode: .fit,
            force: 2.0,
            maximumPossibleForce: 4.0,
            altitudeAngle: .pi / 4,
            azimuthAngle: 0
        )
        XCTAssertEqual(sample, PencilSample(eventType: PencilEventMapper.move, x: 0.5, y: 0.5, pressureOrDistance: 0.5, rotation: 90, tilt: 45))
    }

    func testLiftingTheTipSendsNoPressure() {
        let sample = PencilEventMapper.contactSample(
            phase: .ended,
            point: CGPoint(x: 10, y: 10),
            in: CGSize(width: 1920, height: 1080),
            videoSize: video,
            scalingMode: .fit,
            force: 3,
            maximumPossibleForce: 4,
            altitudeAngle: .pi / 4,
            azimuthAngle: 0
        )
        XCTAssertEqual(sample?.eventType, PencilEventMapper.up)
        XCTAssertEqual(sample?.pressureOrDistance, 0)
    }

    func testAnUprightPencilHasNoRotation() {
        let sample = PencilEventMapper.contactSample(
            phase: .began,
            point: CGPoint(x: 10, y: 10),
            in: CGSize(width: 1920, height: 1080),
            videoSize: video,
            scalingMode: .fit,
            force: 1,
            maximumPossibleForce: 4,
            altitudeAngle: .pi / 2,
            azimuthAngle: 1.2
        )
        XCTAssertEqual(sample?.tilt, 0)
        XCTAssertEqual(sample?.rotation, PencilEventMapper.unknownRotation)
    }

    func testAStationaryTouchMakesNoSample() {
        let sample = PencilEventMapper.contactSample(
            phase: .stationary,
            point: .zero,
            in: CGSize(width: 1920, height: 1080),
            videoSize: video,
            scalingMode: .fit,
            force: 1,
            maximumPossibleForce: 4,
            altitudeAngle: 0,
            azimuthAngle: 0
        )
        XCTAssertNil(sample)
    }

    func testAHoverSampleCarriesDistanceInsteadOfPressure() {
        let sample = PencilEventMapper.hoverSample(
            point: CGPoint(x: 480, y: 270),
            in: CGSize(width: 1920, height: 1080),
            videoSize: video,
            scalingMode: .fit,
            zOffset: 0.6,
            altitudeAngle: 0,
            azimuthAngle: -.pi / 2
        )
        XCTAssertEqual(sample?.eventType, PencilEventMapper.hover)
        XCTAssertEqual(sample?.x, 0.25)
        XCTAssertEqual(sample?.y, 0.25)
        XCTAssertEqual(sample?.pressureOrDistance ?? 0, 0.6, accuracy: 0.0001)
        XCTAssertEqual(sample?.tilt, 90)
        XCTAssertEqual(sample?.rotation, 0)
    }

    func testLeavingKeepsTheLastPositionAndClearsTheDistance() {
        let hovering = PencilSample(eventType: PencilEventMapper.hover, x: 0.3, y: 0.7, pressureOrDistance: 0.4, rotation: 10, tilt: 20)
        let leaving = hovering.with(eventType: PencilEventMapper.hoverLeave)
        XCTAssertEqual(leaving.eventType, PencilEventMapper.hoverLeave)
        XCTAssertEqual(leaving.x, 0.3)
        XCTAssertEqual(leaving.y, 0.7)
        XCTAssertEqual(leaving.pressureOrDistance, 0)
    }
}
