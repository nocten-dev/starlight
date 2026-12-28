import Foundation

public enum StreamPointerMode: Equatable, Sendable {
    /// the pointer is locked to the stream: raw deltas go to the host
    case relative
    /// the ipad keeps the pointer (slide over, small window): where it is goes to the host
    case absolute
    /// released with ctrl+option+shift: nothing goes to the host
    case released
}

public enum StreamPointerPolicy {
    /// `isLocked` is what the system says about the stream's scene, not what the app asked for.
    public static func mode(isCaptured: Bool, isLocked: Bool, externalDisplay: Bool = false) -> StreamPointerMode {
        guard isCaptured else { return .released }
        return (isLocked || externalDisplay) ? .relative : .absolute
    }

    /// nil unless the pointer is absolute; a point on a bar or past the crop lands on the nearest edge of the picture.
    public static func position(
        of point: CGPoint,
        in viewSize: CGSize,
        videoSize: CGSize,
        scalingMode: VideoScalingMode,
        mode: StreamPointerMode
    ) -> MappedTouchPosition? {
        guard mode == .absolute else { return nil }
        return TouchCoordinateMapper.map(point: point, in: viewSize, videoSize: videoSize, scalingMode: scalingMode)
    }
}

/// One answer for the keyboard/mouse input and the touch surface about who owns the pointer.
public final class StreamPointerState: @unchecked Sendable {
    public static let shared = StreamPointerState()

    private let lock = NSLock()
    private var captured = true
    private var locked = false
    private var externalDisplay = false

    public init() {}

    public var mode: StreamPointerMode {
        lock.lock()
        defer { lock.unlock() }
        return StreamPointerPolicy.mode(isCaptured: captured, isLocked: locked, externalDisplay: externalDisplay)
    }

    public func setCaptured(_ value: Bool) {
        lock.lock()
        captured = value
        lock.unlock()
    }

    public func setLocked(_ value: Bool) {
        lock.lock()
        locked = value
        lock.unlock()
    }

    public func setExternalDisplay(_ value: Bool) {
        lock.lock()
        externalDisplay = value
        lock.unlock()
    }
}

public extension Notification.Name {
    static let streamInputCaptureDidChange = Notification.Name("starlight.streamInputCaptureDidChange")
}
