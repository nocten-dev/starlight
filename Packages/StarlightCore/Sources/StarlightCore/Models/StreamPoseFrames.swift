import CoreGraphics

public struct StreamPoseFrames: Equatable, Sendable {
    public var video: CGRect
    public var controls: CGRect
    public var rail: CGRect?
    public var railIsHorizontal = false
    public var stripEdge: StreamStripEdge?
    public var area: CGRect?

    public init(
        video: CGRect,
        controls: CGRect,
        rail: CGRect? = nil,
        railIsHorizontal: Bool = false,
        stripEdge: StreamStripEdge? = nil,
        area: CGRect? = nil
    ) {
        self.video = video
        self.controls = controls
        self.rail = rail
        self.railIsHorizontal = railIsHorizontal
        self.stripEdge = stripEdge
        self.area = area
    }

    public var pictureArea: CGRect { area ?? video }

    public var usesCameraStrip: Bool { stripEdge != nil }
}

public enum StreamBookMetrics {
    public static func columnWidth(forWidth width: CGFloat) -> CGFloat {
        min(176, width * 0.185)
    }
}

extension StreamPoseResolver {
    public static let minimumRailHeight: CGFloat = 304

    public static func frames(
        for pose: StreamPose,
        inputs: StreamPoseInputs,
        hasRail: Bool,
        railFloats: Bool = false,
        videoAspect: CGFloat = 16.0 / 9.0,
        hasShoulders: Bool = true
    ) -> StreamPoseFrames {
        let bounds = CGRect(origin: .zero, size: inputs.size)
        let railWidth = hasRail ? StreamRailMetrics.width : 0
        // a floating rail hides over the picture, so the picture keeps its column and only the pad stays clear of it
        let railColumn = railFloats ? 0 : railWidth

        switch pose {
        case .overlay:
            if let strip = cameraStripFrames(inputs: inputs, hasRail: hasRail) { return strip }
            let full = CGRect(x: 0, y: 0, width: bounds.width - railColumn, height: bounds.height)
            let cleared = clearingPanelCorners(full, in: bounds, camera: inputs.camera)
            let video = inputs.camera?.screen != nil ? pinnedLandscape(cleared) : clearingCameraInsets(cleared, in: bounds, camera: inputs.camera)
            let railX = bounds.width - railWidth
            let controls = CGRect(x: cleared.minX, y: cleared.minY, width: max(0, min(cleared.maxX, railX) - cleared.minX), height: cleared.height)
            return StreamPoseFrames(video: video, controls: controls, rail: railFrame(x: railX, height: bounds.height, width: railWidth))

        case .upright, .laptop:
            let (top, bottom) = horizontalHalves(bounds: bounds, fold: inputs.fold)
            let pictureArea = deckPictureArea(top: top, camera: inputs.camera)
            let video = fitted(aspect: videoAspect, in: pictureArea, anchoredToTop: true)
            let baseControls = pose == .laptop
                ? bottom
                : CGRect(x: 0, y: video.maxY, width: bounds.width, height: bounds.height - video.maxY)

            guard hasRail else {
                return StreamPoseFrames(video: video, controls: baseControls, rail: nil, area: pictureArea)
            }

            if let below = railBelow(video: video, region: top, avoiding: inputs.fold) {
                let controls = pose == .laptop
                    ? bottom
                    : CGRect(x: 0, y: top.maxY, width: bounds.width, height: bounds.height - top.maxY)
                return StreamPoseFrames(video: video, controls: controls, rail: below, railIsHorizontal: true, area: pictureArea)
            }

            if let inGap = railInControlsTop(controls: baseControls, hasShoulders: hasShoulders) {
                return StreamPoseFrames(video: video, controls: baseControls, rail: inGap, railIsHorizontal: true, area: pictureArea)
            }

            let stripTop = pose == .laptop ? bottom.minY : video.maxY
            let railSize = StreamRailMetrics.horizontalSize
            let stripHeight = railSize.height + 2 * railStripMargin
            let railY = min(stripTop + railStripMargin, max(stripTop, bounds.maxY - railSize.height))
            let railX = bounds.midX - railSize.width / 2
            let carvedRail = CGRect(x: railX, y: railY, width: railSize.width, height: railSize.height)
            let controlsTop = min(bounds.maxY, stripTop + stripHeight)
            let controls = CGRect(x: 0, y: controlsTop, width: bounds.width, height: bounds.maxY - controlsTop)
            return StreamPoseFrames(video: video, controls: controls, rail: carvedRail, railIsHorizontal: true, area: pictureArea)

        case .book:
            let column = StreamBookMetrics.columnWidth(forWidth: bounds.width)
            let area = CGRect(x: column, y: 0, width: bounds.width - 2 * column, height: bounds.height)
            let video = fitted(aspect: videoAspect, in: area, anchoredToTop: true)
            guard hasRail else {
                return StreamPoseFrames(video: video, controls: bounds, rail: nil, area: area)
            }
            if let below = railBelow(video: video, region: area, avoiding: inputs.fold) {
                return StreamPoseFrames(video: video, controls: bounds, rail: below, railIsHorizontal: true, area: area)
            }
            let stripHeight = StreamRailMetrics.horizontalSize.height + 2 * railStripMargin
            let videoRegion = CGRect(
                x: area.minX,
                y: area.minY,
                width: area.width,
                height: max(0, area.height - stripHeight)
            )
            let shrunkVideo = fitted(aspect: videoAspect, in: videoRegion, anchoredToTop: true)
            let rail = railBelow(video: shrunkVideo, region: area, avoiding: inputs.fold)
                ?? railBelow(video: shrunkVideo, region: bounds, avoiding: inputs.fold)
                ?? railBelow(video: shrunkVideo, region: bounds, avoiding: nil)
            return StreamPoseFrames(video: shrunkVideo, controls: bounds, rail: rail, railIsHorizontal: true, area: videoRegion)

        case .tent:
            if let strip = cameraStripFrames(inputs: inputs, hasRail: hasRail) { return strip }
            let full = CGRect(x: 0, y: 0, width: bounds.width - railWidth, height: bounds.height)
            return StreamPoseFrames(
                video: clearingPanelCorners(bounds, in: bounds, camera: inputs.camera),
                controls: clearingPanelCorners(full, in: bounds, camera: inputs.camera),
                rail: railFrame(x: full.maxX, height: bounds.height, width: railWidth)
            )
        }
    }

    // landscape keeps the full height and moves in from the curved sides by the whole corner radius, so only the curve is left black
    public static func clearingPanelCorners(_ rect: CGRect, in bounds: CGRect, camera: StreamCameraInputs?) -> CGRect {
        guard let camera, camera.screen == .inner, camera.scale > 0, camera.clearsCorners else { return rect }
        var result = rect
        if bounds.width > bounds.height {
            let inset = StreamScreen.inner.cornerRadiusPixels / camera.scale
            if rect.minX <= bounds.minX + 0.5 {
                result.origin.x += inset
                result.size.width -= inset
            }
            if rect.maxX >= bounds.maxX - 0.5 { result.size.width -= inset }
            result.size.width = max(0, result.size.width)
            return result
        }
        let inset = StreamSceneMetrics.cornerClearance(radius: StreamScreen.inner.cornerRadiusPixels) / camera.scale
        if rect.minX <= bounds.minX + 0.5 {
            result.origin.x += inset
            result.size.width -= inset
        }
        if rect.minY <= bounds.minY + 0.5 {
            result.origin.y += inset
            result.size.height -= inset
        }
        if rect.maxX >= bounds.maxX - 0.5 { result.size.width -= inset }
        if rect.maxY >= bounds.maxY - 0.5 { result.size.height -= inset }
        result.size.width = max(0, result.size.width)
        result.size.height = max(0, result.size.height)
        return result
    }

    // the half only curves at its two top corners, so it gives up a band that tall and keeps the full width
    public static func deckPictureArea(top: CGRect, camera: StreamCameraInputs?) -> CGRect {
        guard let camera, camera.screen == .inner, camera.scale > 0, camera.clearsCorners else { return top }
        let band = StreamScreen.inner.cornerRadiusPixels / camera.scale
        return CGRect(x: top.minX, y: top.minY + band, width: top.width, height: max(0, top.height - band))
    }

    public static let streamAspectRange: ClosedRange<CGFloat> = (6.0 / 5.0)...(21.0 / 9.0)

    // games want landscape, so an area narrower than the range gets a landscape box on top and the rest goes to controls
    public static func clampedToStreamAspect(_ size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return size }
        let aspect = size.width / size.height
        if aspect < streamAspectRange.lowerBound {
            return CGSize(width: size.width, height: size.width / streamAspectRange.lowerBound)
        }
        if aspect > streamAspectRange.upperBound {
            return CGSize(width: size.height * streamAspectRange.upperBound, height: size.height)
        }
        return size
    }

    public static func streamPixels(for pose: StreamPose, inputs: StreamPoseInputs, hasRail: Bool, railFloats: Bool = false) -> CGSize? {
        guard let scale = inputs.camera?.scale, scale > 0 else { return nil }
        let area = frames(for: pose, inputs: inputs, hasRail: hasRail, railFloats: railFloats, videoAspect: streamAspectRange.lowerBound).pictureArea
        guard area.width > 0, area.height > 0 else { return nil }
        let size = clampedToStreamAspect(area.size)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    // fit and whole screen sizes for one pose, from the same frames the stream view draws
    public static func screenSizes(
        for metrics: StreamSceneMetrics,
        screen: StreamScreen,
        fold: StreamFold?,
        pose: StreamPose,
        hasRail: Bool,
        railFloats: Bool = false,
        wholeScreen: Bool = false
    ) -> StreamScreenSizes {
        let scale = metrics.scale
        let points = CGSize(width: metrics.nativePixels.width / scale, height: metrics.nativePixels.height / scale)
        let layoutPose = layoutPose(pose, wholeScreen: wholeScreen)
        func pixels(clearsCorners: Bool) -> CGSize {
            let camera = StreamCameraInputs(
                leading: metrics.leadingInsetPixels / scale,
                trailing: metrics.trailingInsetPixels / scale,
                scale: scale,
                screen: screen,
                clearsCorners: clearsCorners
            )
            let inputs = StreamPoseInputs(size: points, fold: fold, camera: camera)
            return streamPixels(for: layoutPose, inputs: inputs, hasRail: hasRail, railFloats: railFloats) ?? metrics.nativePixels
        }
        return StreamScreenSizes(native: pixels(clearsCorners: false), safeArea: pixels(clearsCorners: true))
    }

    // a phone camera inset too narrow to hold the rail still keeps a fitted picture out of it
    private static func clearingCameraInsets(_ rect: CGRect, in bounds: CGRect, camera: StreamCameraInputs?) -> CGRect {
        guard let camera, camera.clearsCorners else { return rect }
        let minX = max(rect.minX, bounds.minX + camera.leading)
        let maxX = min(rect.maxX, bounds.maxX - camera.trailing)
        return CGRect(x: minX, y: rect.minY, width: max(0, maxX - minX), height: rect.height)
    }

    private static func pinnedLandscape(_ rect: CGRect) -> CGRect {
        let size = clampedToStreamAspect(rect.size)
        return CGRect(x: rect.minX, y: rect.minY, width: size.width, height: size.height)
    }

    public static func deckPictureArea(for inputs: StreamPoseInputs) -> CGRect? {
        let pose = resolve(inputs)
        guard pose == .upright || pose == .laptop, inputs.camera?.screen == .inner else { return nil }
        let (top, _) = horizontalHalves(bounds: CGRect(origin: .zero, size: inputs.size), fold: inputs.fold)
        return deckPictureArea(top: top, camera: inputs.camera)
    }

    public static func safeRect(for inputs: StreamPoseInputs) -> StreamSafeRect? {
        guard let camera = inputs.camera, camera.scale > 0, inputs.size.width > 0, inputs.size.height > 0 else { return nil }
        let scale = camera.scale
        let metrics = StreamSceneMetrics(
            nativePixels: CGSize(width: inputs.size.width * scale, height: inputs.size.height * scale),
            leadingInsetPixels: camera.leading * scale,
            trailingInsetPixels: camera.trailing * scale,
            scale: scale
        )
        let safe = metrics.safeRect(screen: camera.screen, bigCornersOnTop: camera.bigCornersOnTop)
        guard let strip = safe.strip else { return nil }
        func points(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX / scale, y: rect.minY / scale, width: rect.width / scale, height: rect.height / scale)
        }
        return StreamSafeRect(rect: points(safe.rect), strip: points(strip), edge: safe.edge)
    }

    private static func cameraStripFrames(inputs: StreamPoseInputs, hasRail: Bool) -> StreamPoseFrames? {
        guard let safe = safeRect(for: inputs), let strip = safe.strip, let edge = safe.edge else { return nil }
        let wholePanel = inputs.camera?.clearsCorners == false
        let horizontal = !edge.isSide
        let railSize = horizontal
            ? StreamRailMetrics.horizontalSize
            : CGSize(width: StreamRailMetrics.width, height: strip.height)
        let rail = hasRail
            ? CGRect(
                x: strip.midX - railSize.width / 2,
                y: strip.midY - railSize.height / 2,
                width: railSize.width,
                height: railSize.height
            )
            : nil
        // whole screen runs the picture under the camera strip and the rail floats over it
        let video = wholePanel ? CGRect(origin: .zero, size: inputs.size) : safe.rect
        return StreamPoseFrames(video: video, controls: video, rail: rail, railIsHorizontal: horizontal, stripEdge: wholePanel ? nil : edge)
    }

    private static func fitted(aspect: CGFloat, in area: CGRect, anchoredToTop: Bool) -> CGRect {
        guard aspect > 0, area.width > 0, area.height > 0 else { return area }
        let width = min(area.width, area.height * aspect)
        let height = min(area.height, width / aspect)
        return CGRect(
            x: area.minX + (area.width - width) / 2,
            y: anchoredToTop ? area.minY : area.minY + (area.height - height) / 2,
            width: width,
            height: height
        )
    }

    public static let railStripMargin = StreamRailMetrics.stripMargin

    public static func railFitsBelow(video: CGRect, region: CGRect, avoiding fold: StreamFold? = nil) -> Bool {
        railBelow(video: video, region: region, avoiding: fold) != nil
    }

    public static func railBelow(video: CGRect, region: CGRect, avoiding fold: StreamFold? = nil) -> CGRect? {
        let size = StreamRailMetrics.horizontalSize
        let stripHeight = region.maxY - video.maxY
        guard stripHeight >= size.height + 2 * railStripMargin, region.width >= size.width else { return nil }
        let y = video.maxY + (stripHeight - size.height) / 2
        let centered = CGRect(x: region.midX - size.width / 2, y: y, width: size.width, height: size.height)
        guard let fold, fold.axis == .vertical, centered.intersects(fold.frame) else { return centered }
        let rightPage = CGRect(x: fold.frame.maxX, y: y, width: region.maxX - fold.frame.maxX, height: size.height)
        guard rightPage.width >= size.width else { return nil }
        return CGRect(x: rightPage.midX - size.width / 2, y: y, width: size.width, height: size.height)
    }

    public static func railInControlsTop(controls: CGRect, hasShoulders: Bool) -> CGRect? {
        let size = StreamRailMetrics.horizontalSize
        guard controls.height >= size.height + 2 * railStripMargin else { return nil }
        if !hasShoulders {
            guard controls.width - 2 * railStripMargin >= size.width else { return nil }
            let y = controls.minY + railStripMargin
            return CGRect(x: controls.midX - size.width / 2, y: y, width: size.width, height: size.height)
        }
        let gap = OnScreenControlsMetrics.portraitShoulderGap(in: controls)
        guard gap.width - 2 * railStripMargin >= size.width else { return nil }
        let centeredY = gap.midY - size.height / 2
        let y = min(max(centeredY, controls.minY + railStripMargin), controls.maxY - size.height)
        return CGRect(x: gap.midX - size.width / 2, y: y, width: size.width, height: size.height)
    }

    private static func railFrame(x: CGFloat, height: CGFloat, width: CGFloat) -> CGRect? {
        width > 0 ? CGRect(x: x, y: 0, width: width, height: height) : nil
    }

    public static func horizontalHalves(bounds: CGRect, fold: StreamFold?) -> (top: CGRect, bottom: CGRect) {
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
