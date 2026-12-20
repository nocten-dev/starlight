import CoreGraphics

enum StreamHingeStatus: Equatable, Sendable {
    case unknown
    case closed
    case partiallyOpen
    case fullyOpen
}

struct StreamFold: Equatable, Sendable {
    enum Axis: Equatable, Sendable {
        case horizontal
        case vertical
    }

    let frame: CGRect
    let isActive: Bool

    var axis: Axis {
        frame.width >= frame.height ? .horizontal : .vertical
    }
}

struct StreamCameraInputs: Equatable, Sendable {
    var leading: CGFloat
    var trailing: CGFloat
    var scale: CGFloat
    var screen: StreamScreen?
    var bigCornersOnTop = false
}

struct StreamPoseInputs: Equatable, Sendable {
    var size: CGSize
    var hingeStatus: StreamHingeStatus = .unknown
    var hingeAngle: Double = 0
    var fold: StreamFold?
    var camera: StreamCameraInputs?
}

enum StreamPose: Equatable, Sendable {
    case overlay
    case upright
    case laptop
    case book
    case tent
}

enum StreamPoseResolver {
    static let tentEnterAngle = 0.2
    static let tentExitAngle = 0.1

    static func resolve(_ inputs: StreamPoseInputs, previous: StreamPose? = nil) -> StreamPose {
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
