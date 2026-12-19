import CoreGraphics

struct StreamPoseFrames: Equatable, Sendable {
    var video: CGRect
    var controls: CGRect
    var rail: CGRect?
}

extension StreamPoseResolver {
    static func frames(for pose: StreamPose, inputs: StreamPoseInputs, hasRail: Bool) -> StreamPoseFrames {
        let bounds = CGRect(origin: .zero, size: inputs.size)
        let railWidth = hasRail ? StreamRailMetrics.width : 0

        switch pose {
        case .overlay:
            let video = CGRect(x: 0, y: 0, width: bounds.width - railWidth, height: bounds.height)
            return StreamPoseFrames(video: video, controls: video, rail: railFrame(x: video.maxX, height: bounds.height, width: railWidth))

        case .upright, .laptop:
            let (top, bottom) = horizontalHalves(bounds: bounds, fold: inputs.fold)
            let video = CGRect(x: 0, y: 0, width: top.width - railWidth, height: top.height)
            return StreamPoseFrames(video: video, controls: bottom, rail: railFrame(x: video.maxX, height: top.height, width: railWidth))

        case .book:
            let (leading, trailing) = verticalHalves(bounds: bounds, fold: inputs.fold)
            let controls = CGRect(x: trailing.minX, y: 0, width: trailing.width - railWidth, height: bounds.height)
            return StreamPoseFrames(video: leading, controls: controls, rail: railFrame(x: controls.maxX, height: bounds.height, width: railWidth))

        case .tent:
            let rail = hasRail
                ? CGRect(x: bounds.width - StreamRailMetrics.width, y: 0, width: StreamRailMetrics.width, height: bounds.height)
                : nil
            return StreamPoseFrames(video: bounds, controls: bounds, rail: rail)
        }
    }

    private static func railFrame(x: CGFloat, height: CGFloat, width: CGFloat) -> CGRect? {
        width > 0 ? CGRect(x: x, y: 0, width: width, height: height) : nil
    }

    private static func horizontalHalves(bounds: CGRect, fold: StreamFold?) -> (top: CGRect, bottom: CGRect) {
        let fold = fold.flatMap { $0.axis == .horizontal ? $0 : nil }
        let mid = fold?.frame.midY ?? bounds.midY
        let gap = fold.map { $0.isActive ? $0.frame.height : 0 } ?? 0
        let topHeight = max(0, mid - gap / 2)
        let bottomY = min(bounds.height, mid + gap / 2)
        return (
            CGRect(x: 0, y: 0, width: bounds.width, height: topHeight),
            CGRect(x: 0, y: bottomY, width: bounds.width, height: bounds.height - bottomY)
        )
    }

    private static func verticalHalves(bounds: CGRect, fold: StreamFold?) -> (leading: CGRect, trailing: CGRect) {
        let fold = fold.flatMap { $0.axis == .vertical ? $0 : nil }
        let mid = fold?.frame.midX ?? bounds.midX
        let gap = fold.map { $0.isActive ? $0.frame.width : 0 } ?? 0
        let leadingWidth = max(0, mid - gap / 2)
        let trailingX = min(bounds.width, mid + gap / 2)
        return (
            CGRect(x: 0, y: 0, width: leadingWidth, height: bounds.height),
            CGRect(x: trailingX, y: 0, width: bounds.width - trailingX, height: bounds.height)
        )
    }
}
