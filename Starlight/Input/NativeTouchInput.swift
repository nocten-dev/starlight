import CoreGraphics
import UIKit

struct NativeTouchSample: Equatable, Sendable {
    var eventType: UInt8
    var pointerId: UInt32
    /// 0...1 across the drawn picture
    var x: Float
    var y: Float
    /// 0...1 when the hardware reports force, 0 when unknown or lifting
    var pressure: Float
    var contactAreaMajor: Float
    var contactAreaMinor: Float
    var rotation: UInt16
}

enum TouchSurfaceRoute: Equatable, Sendable {
    case trackpad
    case direct
    case nativeTouch
    case dropped
}

enum NativeTouchPolicy {
    static func hostTakesTouch(featureFlags: UInt32) -> Bool {
        featureFlags & UInt32(LI_FF_PEN_TOUCH_EVENTS) != 0
    }

    static func route(
        mode: TouchInputMode,
        featureFlags: UInt32,
        isPictureSurface: Bool,
        pointerMode: StreamPointerMode
    ) -> TouchSurfaceRoute {
        switch mode {
        case .trackpad:
            return .trackpad
        case .direct:
            return .direct
        case .touch:
            guard isPictureSurface else { return .trackpad }
            guard hostTakesTouch(featureFlags: featureFlags) else { return .direct }
            return pointerMode == .released ? .dropped : .nativeTouch
        }
    }
}

/// Assigns compact, stable UInt32 pointer IDs per active finger and reuses freed IDs.
struct TouchPointerTracker<Key: Hashable> {
    private var activeIDs: [Key: UInt32] = [:]

    var isEmpty: Bool { activeIDs.isEmpty }
    var activeCount: Int { activeIDs.count }

    mutating func begin(_ key: Key) -> UInt32 {
        if let existing = activeIDs[key] {
            return existing
        }
        let inUse = Set(activeIDs.values)
        var candidate: UInt32 = 1
        while inUse.contains(candidate) {
            candidate &+= 1
            if candidate == 0 { candidate = 1 }
        }
        activeIDs[key] = candidate
        return candidate
    }

    func pointerID(for key: Key) -> UInt32? {
        activeIDs[key]
    }

    mutating func end(_ key: Key) -> UInt32? {
        activeIDs.removeValue(forKey: key)
    }

    mutating func cancelAll() -> [UInt32] {
        let ids = activeIDs.values.sorted()
        activeIDs.removeAll()
        return ids
    }
}

enum NativeTouchEventMapper {
    static let down = UInt8(LI_TOUCH_EVENT_DOWN)
    static let move = UInt8(LI_TOUCH_EVENT_MOVE)
    static let up = UInt8(LI_TOUCH_EVENT_UP)
    static let cancel = UInt8(LI_TOUCH_EVENT_CANCEL)
    static let unknownRotation = UInt16(LI_ROT_UNKNOWN)

    /// 0 when the hardware reports no finger force, which the host reads as unknown pressure.
    static func pressure(force: CGFloat, maximumPossibleForce: CGFloat) -> Float {
        guard maximumPossibleForce > 0, force.isFinite, force > 0 else { return 0 }
        return Float(min(max(force / maximumPossibleForce, 0), 1))
    }

    /// Circular contact diameter normalized to the drawn picture; 0 when majorRadius is unavailable.
    static func contactArea(
        majorRadius: CGFloat,
        in viewSize: CGSize,
        videoSize: CGSize,
        scalingMode: VideoScalingMode
    ) -> (major: Float, minor: Float) {
        guard majorRadius.isFinite, majorRadius > 0, viewSize.width > 1, viewSize.height > 1 else {
            return (0, 0)
        }
        let drawn = TouchCoordinateMapper.drawnVideoRect(in: viewSize, videoSize: videoSize, scalingMode: scalingMode)
        let ref = max(drawn.width, drawn.height)
        guard ref > 0 else { return (0, 0) }
        let diameter = Float(min(max((2 * majorRadius) / ref, 0), 1))
        return (diameter, diameter)
    }

    static func sample(
        phase: UITouch.Phase,
        pointerId: UInt32,
        point: CGPoint,
        in viewSize: CGSize,
        videoSize: CGSize,
        scalingMode: VideoScalingMode,
        force: CGFloat,
        maximumPossibleForce: CGFloat,
        majorRadius: CGFloat
    ) -> NativeTouchSample? {
        guard let eventType = PencilEventMapper.eventType(for: phase),
              let position = PencilEventMapper.normalizedPosition(
                of: point,
                in: viewSize,
                videoSize: videoSize,
                scalingMode: scalingMode
              ) else {
            return nil
        }
        let lifting = eventType == up || eventType == cancel
        let area = lifting
            ? (major: Float(0), minor: Float(0))
            : contactArea(majorRadius: majorRadius, in: viewSize, videoSize: videoSize, scalingMode: scalingMode)
        return NativeTouchSample(
            eventType: eventType,
            pointerId: pointerId,
            x: position.x,
            y: position.y,
            pressure: lifting ? 0 : pressure(force: force, maximumPossibleForce: maximumPossibleForce),
            contactAreaMajor: area.major,
            contactAreaMinor: area.minor,
            rotation: unknownRotation
        )
    }

    static func cancelSample(pointerId: UInt32) -> NativeTouchSample {
        NativeTouchSample(
            eventType: cancel,
            pointerId: pointerId,
            x: 0,
            y: 0,
            pressure: 0,
            contactAreaMajor: 0,
            contactAreaMinor: 0,
            rotation: unknownRotation
        )
    }
}

enum NativeTouchSender {
    static func send(_ sample: NativeTouchSample) {
        _ = LiSendTouchEvent(
            sample.eventType,
            sample.pointerId,
            sample.x,
            sample.y,
            sample.pressure,
            sample.contactAreaMajor,
            sample.contactAreaMinor,
            sample.rotation
        )
    }
}
