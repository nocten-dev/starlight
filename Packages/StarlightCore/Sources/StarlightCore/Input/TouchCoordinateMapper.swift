import CoreGraphics

public struct MappedTouchPosition: Equatable {
    public let x: Int16
    public let y: Int16
    public let referenceWidth: Int16
    public let referenceHeight: Int16

    public init(
        x: Int16,
        y: Int16,
        referenceWidth: Int16,
        referenceHeight: Int16
    ) {
        self.x = x
        self.y = y
        self.referenceWidth = referenceWidth
        self.referenceHeight = referenceHeight
    }
}

public enum TouchCoordinateMapper {
    /// Where the picture is drawn in the view: the letterbox and pillarbox bars are outside it, a fill crop reaches past the view.
    public static func drawnVideoRect(in viewSize: CGSize, videoSize: CGSize, scalingMode: VideoScalingMode) -> CGRect {
        let whole = CGRect(origin: .zero, size: viewSize)
        guard videoSize.width > 1, videoSize.height > 1 else { return whole }
        let scale: CGFloat
        switch scalingMode {
        case .stretch: return whole
        case .fit: scale = min(viewSize.width / videoSize.width, viewSize.height / videoSize.height)
        case .fill: scale = max(viewSize.width / videoSize.width, viewSize.height / videoSize.height)
        }
        let size = CGSize(width: videoSize.width * scale, height: videoSize.height * scale)
        return CGRect(
            x: (viewSize.width - size.width) * 0.5,
            y: (viewSize.height - size.height) * 0.5,
            width: size.width,
            height: size.height
        )
    }

    /// Maps a point in the display view's bounds to stream coordinates accounting for `AVLayerVideoGravity`.
    public static func map(
        point: CGPoint,
        in viewSize: CGSize,
        videoSize: CGSize,
        scalingMode: VideoScalingMode
    ) -> MappedTouchPosition? {
        guard viewSize.width > 1, viewSize.height > 1 else { return nil }

        guard videoSize.width > 1, videoSize.height > 1 else {
            let clampedX = max(0, min(viewSize.width, point.x))
            let clampedY = max(0, min(viewSize.height, point.y))
            return MappedTouchPosition(
                x: Int16(clamping: Int(clampedX.rounded())),
                y: Int16(clamping: Int(clampedY.rounded())),
                referenceWidth: Int16(clamping: Int(viewSize.width.rounded())),
                referenceHeight: Int16(clamping: Int(viewSize.height.rounded()))
            )
        }

        let drawn = drawnVideoRect(in: viewSize, videoSize: videoSize, scalingMode: scalingMode)
        let clampedNormX = max(0, min(1, (point.x - drawn.minX) / drawn.width))
        let clampedNormY = max(0, min(1, (point.y - drawn.minY) / drawn.height))
        let refW = max(1, Int(videoSize.width.rounded()))
        let refH = max(1, Int(videoSize.height.rounded()))
        let mappedX = Int((clampedNormX * CGFloat(refW)).rounded())
        let mappedY = Int((clampedNormY * CGFloat(refH)).rounded())

        return MappedTouchPosition(
            x: Int16(clamping: mappedX),
            y: Int16(clamping: mappedY),
            referenceWidth: Int16(clamping: refW),
            referenceHeight: Int16(clamping: refH)
        )
    }
}
