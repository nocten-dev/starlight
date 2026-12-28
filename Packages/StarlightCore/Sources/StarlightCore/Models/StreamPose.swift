import CoreGraphics

public enum StreamHingeStatus: Equatable, Sendable {
    case unknown
    case closed
    case partiallyOpen
    case fullyOpen
}

public struct StreamFold: Equatable, Sendable {
    public enum Axis: Equatable, Sendable {
        case horizontal
        case vertical
    }

    public let frame: CGRect
    public let isActive: Bool

    public init(
        frame: CGRect,
        isActive: Bool
    ) {
        self.frame = frame
        self.isActive = isActive
    }

    public var axis: Axis {
        frame.width >= frame.height ? .horizontal : .vertical
    }
}

public struct StreamCameraInputs: Equatable, Sendable {
    public var leading: CGFloat
    public var trailing: CGFloat
    public var scale: CGFloat
    public var screen: StreamScreen?
    public var bigCornersOnTop = false
    public var clearsCorners = true

    public init(
        leading: CGFloat,
        trailing: CGFloat,
        scale: CGFloat,
        screen: StreamScreen? = nil,
        bigCornersOnTop: Bool = false,
        clearsCorners: Bool = true
    ) {
        self.leading = leading
        self.trailing = trailing
        self.scale = scale
        self.screen = screen
        self.bigCornersOnTop = bigCornersOnTop
        self.clearsCorners = clearsCorners
    }
}

public struct StreamPoseInputs: Equatable, Sendable {
    public var size: CGSize
    public var hingeStatus: StreamHingeStatus = .unknown
    public var hingeAngle: Double = 0
    public var fold: StreamFold?
    public var camera: StreamCameraInputs?

    public init(
        size: CGSize,
        hingeStatus: StreamHingeStatus = .unknown,
        hingeAngle: Double = 0,
        fold: StreamFold? = nil,
        camera: StreamCameraInputs? = nil
    ) {
        self.size = size
        self.hingeStatus = hingeStatus
        self.hingeAngle = hingeAngle
        self.fold = fold
        self.camera = camera
    }
}

public enum StreamPose: Equatable, Sendable {
    case overlay
    case upright
    case laptop
    case book
    case tent
}

public enum StreamPoseResolver {
    public static let tentEnterAngle = 0.2
    public static let tentExitAngle = 0.1

    public static func resolve(_ inputs: StreamPoseInputs, previous: StreamPose? = nil) -> StreamPose {
        let size = inputs.size
        guard size.width > 0, size.height > 0 else { return .overlay }

        if inputs.hingeStatus == .closed {
            let threshold = previous == .tent ? tentExitAngle : tentEnterAngle
            let landscape = size.width > size.height
            return landscape && inputs.hingeAngle > threshold ? .tent : .overlay
        }

        guard let fold = inputs.fold, spansWindow(fold, in: size) else { return .overlay }

        switch (fold.axis, fold.isActive) {
        case (.horizontal, true): return .laptop
        case (.horizontal, false): return .upright
        case (.vertical, true): return .book
        case (.vertical, false): return .overlay
        }
    }

    // whole screen drops the split layouts and floats the controls over the picture, tent has nothing to split
    public static func layoutPose(_ pose: StreamPose, wholeScreen: Bool) -> StreamPose {
        guard wholeScreen else { return pose }
        switch pose {
        case .upright, .laptop, .book: return .overlay
        case .overlay, .tent: return pose
        }
    }

    private static func spansWindow(_ fold: StreamFold, in size: CGSize) -> Bool {
        let frame = fold.frame
        switch fold.axis {
        case .horizontal:
            return frame.width >= size.width * 0.9
                && (size.height * 0.25...size.height * 0.75).contains(frame.midY)
        case .vertical:
            return frame.height >= size.height * 0.9
                && (size.width * 0.25...size.width * 0.75).contains(frame.midX)
        }
    }
}
