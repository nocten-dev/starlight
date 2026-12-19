import CoreGraphics

struct StreamPoseFrames: Equatable, Sendable {
    var video: CGRect
    var controls: CGRect
    var rail: CGRect?
}

enum StreamBookMetrics {
    static func columnWidth(forWidth width: CGFloat) -> CGFloat {
        min(152, width * 0.16)
    }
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
            let video = fitted(aspect: videoAspect, in: top, anchoredToTop: true)
            let rail = floatingRail(over: video, hasRail: hasRail, limit: top)
            if pose == .laptop {
                return StreamPoseFrames(video: video, controls: bottom, rail: rail)
            }
            let controlsTop = max(video.maxY, rail?.maxY ?? 0)
            let controls = CGRect(x: 0, y: controlsTop, width: bounds.width, height: bounds.height - controlsTop)
            return StreamPoseFrames(video: video, controls: controls, rail: rail)

        case .book:
            let column = StreamBookMetrics.columnWidth(forWidth: bounds.width)
            let area = CGRect(x: column, y: 0, width: bounds.width - 2 * column, height: bounds.height)
            let video = fitted(aspect: videoAspect, in: area, anchoredToTop: false)
            return StreamPoseFrames(
                video: video,
                controls: bounds,
                rail: floatingRail(over: video, hasRail: hasRail, limit: bounds)
            )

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

    private static func floatingRail(over video: CGRect, hasRail: Bool, limit: CGRect) -> CGRect? {
        guard hasRail else { return nil }
        let height = min(limit.height, max(video.height, minimumRailHeight))
        let y = min(max(video.midY - height / 2, limit.minY), limit.maxY - height)
        return CGRect(x: video.maxX - StreamRailMetrics.width, y: y, width: StreamRailMetrics.width, height: height)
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
}
