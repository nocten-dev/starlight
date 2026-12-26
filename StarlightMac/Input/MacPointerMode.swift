import CoreGraphics
import StarlightCore

enum MacPointerMode: Equatable, Sendable {
    case inactive
    case relative
    case absolute
}

struct MacPointerPosition: Equatable, Sendable {
    let x: Int16
    let y: Int16
    let referenceWidth: Int16
    let referenceHeight: Int16
}

enum MacPointerPolicy {
    static func mode(isStreamActive: Bool, isCaptured: Bool, isWindowKey: Bool = true) -> MacPointerMode {
        guard isStreamActive, isWindowKey else { return .inactive }
        return isCaptured ? .relative : .absolute
    }

    static func drawnVideoRect(
        in viewSize: CGSize,
        videoSize: CGSize,
        scalingMode: VideoScalingMode = .fit
    ) -> CGRect {
        guard viewSize.width > 1, viewSize.height > 1 else { return .zero }
        guard videoSize.width > 1, videoSize.height > 1 else {
            return CGRect(origin: .zero, size: viewSize)
        }
        return MacStreamVideoFrame.drawnRect(
            in: viewSize,
            videoAspect: videoSize.width / videoSize.height,
            scalingMode: scalingMode
        )
    }

    static func isOverPicture(
        _ point: CGPoint,
        in viewSize: CGSize,
        videoSize: CGSize,
        scalingMode: VideoScalingMode = .fit,
        isFlipped: Bool = false
    ) -> Bool {
        let drawn = drawnVideoRect(in: viewSize, videoSize: videoSize, scalingMode: scalingMode)
        let visible = drawn.intersection(CGRect(origin: .zero, size: viewSize))
        guard !visible.isNull, visible.width > 0, visible.height > 0 else { return false }
        let topLeftY = isFlipped ? point.y : (viewSize.height - point.y)
        return point.x >= visible.minX
            && point.x <= visible.maxX
            && topLeftY >= visible.minY
            && topLeftY <= visible.maxY
    }

    // AppKit NSView defaults to a bottom-left origin; Limelight expects top-left stream coordinates.
    static func position(
        of point: CGPoint,
        in viewSize: CGSize,
        videoSize: CGSize,
        mode: MacPointerMode,
        scalingMode: VideoScalingMode = .fit,
        isFlipped: Bool = false
    ) -> MacPointerPosition? {
        guard mode == .absolute else { return nil }
        guard viewSize.width > 1, viewSize.height > 1 else { return nil }

        let topLeftY = isFlipped ? point.y : (viewSize.height - point.y)
        let clampedX = max(0, min(viewSize.width, point.x))
        let clampedY = max(0, min(viewSize.height, topLeftY))

        guard videoSize.width > 1, videoSize.height > 1 else {
            return MacPointerPosition(
                x: Int16(clamping: Int(clampedX.rounded())),
                y: Int16(clamping: Int(clampedY.rounded())),
                referenceWidth: Int16(clamping: Int(viewSize.width.rounded())),
                referenceHeight: Int16(clamping: Int(viewSize.height.rounded()))
            )
        }

        let drawn = drawnVideoRect(in: viewSize, videoSize: videoSize, scalingMode: scalingMode)
        guard drawn.width > 0, drawn.height > 0 else { return nil }

        let normX = max(0, min(1, (clampedX - drawn.minX) / drawn.width))
        let normY = max(0, min(1, (clampedY - drawn.minY) / drawn.height))
        let refW = max(1, Int(videoSize.width.rounded()))
        let refH = max(1, Int(videoSize.height.rounded()))
        let mappedX = Int((normX * CGFloat(refW)).rounded())
        let mappedY = Int((normY * CGFloat(refH)).rounded())

        return MacPointerPosition(
            x: Int16(clamping: mappedX),
            y: Int16(clamping: mappedY),
            referenceWidth: Int16(clamping: refW),
            referenceHeight: Int16(clamping: refH)
        )
    }
}
