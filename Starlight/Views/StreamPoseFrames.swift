import CoreGraphics

struct StreamPoseFrames: Equatable, Sendable {
    var video: CGRect
    var controls: CGRect
    var rail: CGRect?
}

extension StreamPoseResolver {
    static let minimumRailHeight: CGFloat = 304

    static func frames(
        for pose: StreamPose,
        inputs: StreamPoseInputs,
        hasRail: Bool,
        videoAspect: CGFloat = 16.0 / 9.0
    ) -> StreamPoseFrames {
        let bounds = CGRect(origin: .zero, size: inputs.size)
        let railWidth = hasRail ? StreamRailMetrics.width : 0

        switch pose {
        case .overlay:
            let video = CGRect(x: 0, y: 0, width: bounds.width - railWidth, height: bounds.height)
            return StreamPoseFrames(video: video, controls: video, rail: railFrame(x: video.maxX, height: bounds.height, width: railWidth))

        case .upright, .laptop:
            let (top, bottom) = horizontalHalves(bounds: bounds, fold: inputs.fold)
            let available = CGSize(width: top.width - railWidth, height: top.height)
            let video = fitted(aspect: videoAspect, in: CGRect(origin: .zero, size: available), anchoredToTop: true)
            let railHeight = pose == .upright ? min(top.height, max(video.height, minimumRailHeight)) : top.height
            let rail = railFrame(x: available.width, height: railHeight, width: railWidth)
            if pose == .laptop {
                return StreamPoseFrames(video: video, controls: bottom, rail: rail)
            }
            let controlsTop = max(video.maxY, rail?.maxY ?? 0)
            let controls = CGRect(x: 0, y: controlsTop, width: bounds.width, height: bounds.height - controlsTop)
            return StreamPoseFrames(video: video, controls: controls, rail: rail)

        case .book:
            let (leading, trailing) = verticalHalves(bounds: bounds, fold: inputs.fold)
            let controls = CGRect(x: trailing.minX, y: 0, width: trailing.width - railWidth, height: bounds.height)
            return StreamPoseFrames(video: leading, controls: controls, rail: railFrame(x: controls.maxX, height: bounds.height, width: railWidth))

        case .tent:
            let controls = CGRect(x: 0, y: 0, width: bounds.width - railWidth, height: bounds.height)
            return StreamPoseFrames(video: bounds, controls: controls, rail: railFrame(x: controls.maxX, height: bounds.height, width: railWidth))
        }
    }

    private static func fitted(aspect: CGFloat, in area: CGRect, anchoredToTop: Bool) -> CGRect {
        guard aspect > 0, area.width > 0, area.height > 0 else { return area }
        let width = min(area.width, area.height * aspect)
        let height = width / aspect
        return CGRect(
            x: area.minX + (area.width - width) / 2,
            y: anchoredToTop ? area.minY : area.minY + (area.height - height) / 2,
            width: width,
            height: height
        )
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
