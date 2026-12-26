import CoreGraphics
import UIKit

/// What `LiSendPenEvent` takes for one pencil sample.
struct PencilSample: Equatable {
    var eventType: UInt8
    /// 0...1 across the drawn picture
    var x: Float
    var y: Float
    /// contact: 0...1 pressure, 0 means unknown. hover: 1...0 distance from the glass, 0 means unknown.
    var pressureOrDistance: Float
    /// degrees from vertical in the screen plane, 0..<360
    var rotation: UInt16
    /// degrees from perpendicular to the screen, 0...90
    var tilt: UInt8

    func with(eventType: UInt8, pressureOrDistance: Float = 0) -> PencilSample {
        var copy = self
        copy.eventType = eventType
        copy.pressureOrDistance = pressureOrDistance
        return copy
    }
}

enum PencilRoute: Equatable {
    /// the host takes no pen events, or this is not the picture surface: the pencil is a finger
    case finger
    /// goes to the host as a pen
    case pen
    /// released with ctrl+option+shift: nothing goes out
    case dropped
}

enum PencilPolicy {
    static func hostTakesPen(featureFlags: UInt32) -> Bool {
        featureFlags & UInt32(LI_FF_PEN_TOUCH_EVENTS) != 0
    }

    static func route(featureFlags: UInt32, pointerMode: StreamPointerMode) -> PencilRoute {
        guard hostTakesPen(featureFlags: featureFlags) else { return .finger }
        return pointerMode == .released ? .dropped : .pen
    }

    /// UIKit has no flag for a pencil hover; a pointer reports zOffset 0 and a hovering tip is always off the glass.
    static func isPencilHover(zOffset: CGFloat) -> Bool {
        zOffset > 0
    }
}

enum PencilEventMapper {
    /// a tip on the glass never reports 0, which the host reads as "pressure unknown"
    static let lightestContactPressure: Float = 0.01

    static let down = UInt8(LI_TOUCH_EVENT_DOWN)
    static let move = UInt8(LI_TOUCH_EVENT_MOVE)
    static let up = UInt8(LI_TOUCH_EVENT_UP)
    static let cancel = UInt8(LI_TOUCH_EVENT_CANCEL)
    static let hover = UInt8(LI_TOUCH_EVENT_HOVER)
    static let hoverLeave = UInt8(LI_TOUCH_EVENT_HOVER_LEAVE)
    static let unknownRotation = UInt16(LI_ROT_UNKNOWN)
    static let unknownTilt = UInt8(LI_TILT_UNKNOWN)

    static func eventType(for phase: UITouch.Phase) -> UInt8? {
        switch phase {
        case .began: return down
        case .moved: return move
        case .ended: return up
        case .cancelled: return cancel
        default: return nil
        }
    }

    /// force over the most the hardware reports; 0 when the hardware gives no maximum
    static func pressure(force: CGFloat, maximumPossibleForce: CGFloat) -> Float {
        guard maximumPossibleForce > 0, force.isFinite else { return 0 }
        let normalized = Float(min(max(force / maximumPossibleForce, 0), 1))
        return max(normalized, lightestContactPressure)
    }

    /// 1 at the far end of hover range, small when close; 0 only when UIKit gave nothing
    static func hoverDistance(zOffset: CGFloat) -> Float {
        guard zOffset.isFinite else { return 0 }
        return Float(min(max(zOffset, 0), 1))
    }

    /// UIKit's altitude is 0 flat on the glass and pi/2 upright; the host wants degrees away from upright.
    static func tilt(altitudeAngle: CGFloat) -> UInt8 {
        guard altitudeAngle.isFinite else { return unknownTilt }
        let degrees = 90 - altitudeAngle * 180 / .pi
        return UInt8(min(max(degrees.rounded(), 0), 90))
    }

    /// UIKit's azimuth is 0 with the cap end toward +x and grows clockwise; the host wants 0 toward the top of the screen.
    static func rotation(azimuthAngle: CGFloat) -> UInt16 {
        guard azimuthAngle.isFinite else { return unknownRotation }
        let degrees = (azimuthAngle * 180 / .pi + 90).rounded()
        let wrapped = degrees.truncatingRemainder(dividingBy: 360)
        return UInt16(wrapped < 0 ? wrapped + 360 : wrapped) % 360
    }

    /// on the drawn picture; a point on a bar or past the crop lands on the nearest picture edge
    static func normalizedPosition(
        of point: CGPoint,
        in viewSize: CGSize,
        videoSize: CGSize,
        scalingMode: VideoScalingMode
    ) -> (x: Float, y: Float)? {
        guard viewSize.width > 1, viewSize.height > 1, point.x.isFinite, point.y.isFinite else { return nil }
        let drawn = TouchCoordinateMapper.drawnVideoRect(in: viewSize, videoSize: videoSize, scalingMode: scalingMode)
        guard drawn.width > 0, drawn.height > 0 else { return nil }
        let x = min(max((point.x - drawn.minX) / drawn.width, 0), 1)
        let y = min(max((point.y - drawn.minY) / drawn.height, 0), 1)
        return (Float(x), Float(y))
    }

    static func contactSample(
        phase: UITouch.Phase,
        point: CGPoint,
        in viewSize: CGSize,
        videoSize: CGSize,
        scalingMode: VideoScalingMode,
        force: CGFloat,
        maximumPossibleForce: CGFloat,
        altitudeAngle: CGFloat,
        azimuthAngle: CGFloat
    ) -> PencilSample? {
        guard let eventType = eventType(for: phase),
              let position = normalizedPosition(of: point, in: viewSize, videoSize: videoSize, scalingMode: scalingMode)
        else { return nil }
        let lifting = eventType == up || eventType == cancel
        let tilt = tilt(altitudeAngle: altitudeAngle)
        return PencilSample(
            eventType: eventType,
            x: position.x,
            y: position.y,
            pressureOrDistance: lifting ? 0 : pressure(force: force, maximumPossibleForce: maximumPossibleForce),
            rotation: rotation(forTilt: tilt, azimuthAngle: azimuthAngle),
            tilt: tilt
        )
    }

    static func hoverSample(
        point: CGPoint,
        in viewSize: CGSize,
        videoSize: CGSize,
        scalingMode: VideoScalingMode,
        zOffset: CGFloat,
        altitudeAngle: CGFloat,
        azimuthAngle: CGFloat
    ) -> PencilSample? {
        guard let position = normalizedPosition(of: point, in: viewSize, videoSize: videoSize, scalingMode: scalingMode) else {
            return nil
        }
        let tilt = tilt(altitudeAngle: altitudeAngle)
        return PencilSample(
            eventType: hover,
            x: position.x,
            y: position.y,
            pressureOrDistance: hoverDistance(zOffset: zOffset),
            rotation: rotation(forTilt: tilt, azimuthAngle: azimuthAngle),
            tilt: tilt
        )
    }

    /// upright, the azimuth means nothing and would only make the brush jitter
    private static func rotation(forTilt tilt: UInt8, azimuthAngle: CGFloat) -> UInt16 {
        tilt == 0 ? unknownRotation : rotation(azimuthAngle: azimuthAngle)
    }
}

enum PencilSender {
    static func send(_ sample: PencilSample) {
        _ = LiSendPenEvent(
            sample.eventType,
            UInt8(LI_TOOL_TYPE_PEN),
            0,
            sample.x,
            sample.y,
            sample.pressureOrDistance,
            0,
            0,
            sample.rotation,
            sample.tilt
        )
    }
}
