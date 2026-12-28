import CoreGraphics
import Foundation

public enum StreamScreen: String, CaseIterable, Identifiable, Sendable {
    case outer
    case inner

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .outer: return "Outer Screen"
        case .inner: return "Inner Screen"
        }
    }

    public var panelPixels: CGSize {
        switch self {
        case .outer: return CGSize(width: 1398, height: 2034)
        case .inner: return CGSize(width: 2007, height: 2853)
        }
    }

    // corner radii come from the iPhone Duo device profile in CoreSimulator (capabilities.plist, displays[].cornerRadius*, in points, at 3x): the outer panel has 59 on its two right corners and 8 on its two left corners in native portrait, the inner panel 55 on all four. in a landscape window the two 59pt corners are on the top edge or on the bottom edge depending on how the phone is held (device landscapeLeft puts them on top). the simulator reports an 84pt landscape inset on a short side of the outer panel, but on the hardware the camera is on the same long edge as the two big corners, so the outer panel is laid out from the orientation and its side insets are ignored (0 here). the inner panel has no landscape insets on the simulator either.
    public var cornerRadiusPixels: CGFloat {
        switch self {
        case .outer: return 59 * 3
        case .inner: return 55 * 3
        }
    }

    public func cornerRadiiPixels(bigCornersOnTop: Bool) -> StreamCornerRadii {
        switch self {
        case .outer:
            let big: CGFloat = 59 * 3
            let small: CGFloat = 8 * 3
            return bigCornersOnTop
                ? StreamCornerRadii(topLeading: big, topTrailing: big, bottomLeading: small, bottomTrailing: small)
                : StreamCornerRadii(topLeading: small, topTrailing: small, bottomLeading: big, bottomTrailing: big)
        case .inner:
            let radius: CGFloat = 55 * 3
            return StreamCornerRadii(topLeading: radius, topTrailing: radius, bottomLeading: radius, bottomTrailing: radius)
        }
    }

    public var landscapeSideInsetsPixels: (camera: CGFloat, opposite: CGFloat) {
        switch self {
        case .outer, .inner: return (0, 0)
        }
    }

    public var tableMetrics: StreamSceneMetrics {
        let sides = landscapeSideInsetsPixels
        return StreamSceneMetrics(
            nativePixels: CGSize(width: panelPixels.height, height: panelPixels.width),
            leadingInsetPixels: sides.camera,
            trailingInsetPixels: sides.opposite
        )
    }

    public func accepts(_ metrics: StreamSceneMetrics) -> Bool {
        let panel = tableMetrics.nativePixels
        return metrics.isLandscape
            && abs(metrics.nativePixels.width - panel.width) <= 4
            && abs(metrics.nativePixels.height - panel.height) <= 4
    }

    public static func classify(nativePixels: CGSize) -> StreamScreen {
        let longSide = max(nativePixels.width, nativePixels.height)
        let midpoint = (outer.panelPixels.height + inner.panelPixels.height) / 2
        return longSide >= midpoint ? .inner : .outer
    }
}

public struct StreamScreenSizes: Equatable, Sendable {
    public let native: CGSize
    public let safeArea: CGSize

    public init(screen: StreamScreen, seen: StreamSceneMetrics?, railBeside: Bool = false) {
        self = StreamPoseResolver.screenSizes(for: seen ?? screen.tableMetrics, screen: screen, fold: nil, pose: .overlay, hasRail: railBeside)
    }

    public init(native: CGSize, safeArea: CGSize) {
        self.native = native
        self.safeArea = safeArea
    }
}

public struct StreamCornerRadii: Equatable, Sendable {
    public var topLeading: CGFloat = 0
    public var topTrailing: CGFloat = 0
    public var bottomLeading: CGFloat = 0
    public var bottomTrailing: CGFloat = 0

    public init(topLeading: CGFloat = 0, topTrailing: CGFloat = 0, bottomLeading: CGFloat = 0, bottomTrailing: CGFloat = 0) {
        self.topLeading = topLeading
        self.topTrailing = topTrailing
        self.bottomLeading = bottomLeading
        self.bottomTrailing = bottomTrailing
    }
}

public enum StreamStripEdge: Equatable, Sendable {
    case leading
    case trailing
    case top
    case bottom

    public var isSide: Bool { self == .leading || self == .trailing }
}

public struct StreamSafeRect: Equatable, Sendable {
    public var rect: CGRect
    public var strip: CGRect?
    public var edge: StreamStripEdge?

    public init(rect: CGRect, strip: CGRect? = nil, edge: StreamStripEdge? = nil) {
        self.rect = rect
        self.strip = strip
        self.edge = edge
    }
}

public struct StreamSceneMetrics: Equatable, Sendable, Codable {
    public let nativePixels: CGSize
    public let leadingInsetPixels: CGFloat
    public let trailingInsetPixels: CGFloat
    public let topInsetPixels: CGFloat
    public let bottomInsetPixels: CGFloat
    public let scale: CGFloat

    public var isLandscape: Bool { nativePixels.width >= nativePixels.height }

    public init(
        nativePixels: CGSize,
        leadingInsetPixels: CGFloat,
        trailingInsetPixels: CGFloat,
        topInsetPixels: CGFloat = 0,
        bottomInsetPixels: CGFloat = 0,
        scale: CGFloat = 3
    ) {
        self.nativePixels = nativePixels
        self.leadingInsetPixels = leadingInsetPixels
        self.trailingInsetPixels = trailingInsetPixels
        self.topInsetPixels = topInsetPixels
        self.bottomInsetPixels = bottomInsetPixels
        self.scale = scale
    }

    private enum CodingKeys: String, CodingKey {
        case nativePixels, leadingInsetPixels, trailingInsetPixels, topInsetPixels, bottomInsetPixels, scale
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        nativePixels = try values.decode(CGSize.self, forKey: .nativePixels)
        leadingInsetPixels = try values.decode(CGFloat.self, forKey: .leadingInsetPixels)
        trailingInsetPixels = try values.decode(CGFloat.self, forKey: .trailingInsetPixels)
        topInsetPixels = try values.decodeIfPresent(CGFloat.self, forKey: .topInsetPixels) ?? 0
        bottomInsetPixels = try values.decodeIfPresent(CGFloat.self, forKey: .bottomInsetPixels) ?? 0
        scale = try values.decodeIfPresent(CGFloat.self, forKey: .scale) ?? 3
    }

    public var railWidthPixels: CGFloat { StreamRailMetrics.width * scale }

    public func safeRect(screen: StreamScreen?, bigCornersOnTop: Bool = false) -> StreamSafeRect {
        if screen == .outer, isLandscape {
            return barSafeRect(screen: .outer, bigCornersOnTop: bigCornersOnTop)
        }

        let camera = max(leadingInsetPixels, trailingInsetPixels)
        if screen == .inner, isLandscape, camera < railWidthPixels {
            return innerLandscapeSafeRect()
        }
        guard isLandscape, camera >= railWidthPixels else {
            let clearance = Self.cornerClearance(radius: screen?.cornerRadiusPixels ?? 0)
            let size = safeAreaPixels(cornerRadiusPixels: screen?.cornerRadiusPixels ?? 0)
            let originX = (nativePixels.width - size.width) / 2
            let originY = (topInsetPixels > 0 || bottomInsetPixels > 0)
                ? max(topInsetPixels, clearance)
                : (nativePixels.height - size.height) / 2
            return StreamSafeRect(rect: CGRect(origin: CGPoint(x: originX, y: originY), size: size), strip: nil, edge: nil)
        }

        let side: StreamStripEdge = leadingInsetPixels > trailingInsetPixels ? .leading : .trailing
        let radii = screen?.cornerRadiiPixels(bigCornersOnTop: side == .leading) ?? StreamCornerRadii()
        let nearTop = side == .leading ? radii.topLeading : radii.topTrailing
        let nearBottom = side == .leading ? radii.bottomLeading : radii.bottomTrailing
        let farTop = side == .leading ? radii.topTrailing : radii.topLeading
        let farBottom = side == .leading ? radii.bottomTrailing : radii.bottomLeading
        let farInset = side == .leading ? trailingInsetPixels : leadingInsetPixels

        func clearance(_ radius: CGFloat) -> CGFloat { Self.cornerClearance(radius: radius) }
        func nearVertical(_ radius: CGFloat) -> CGFloat { radius <= camera ? 0 : clearance(radius) }
        func nearHorizontal(_ radius: CGFloat) -> CGFloat { radius <= camera ? 0 : max(0, clearance(radius) - camera) }

        // the inner screen gives up its far curved side whole and keeps the full height, like the flat layout
        let fullHeight = screen == .inner
        let top = fullHeight ? nearVertical(nearTop) : max(clearance(farTop), nearVertical(nearTop))
        let bottom = fullHeight ? nearVertical(nearBottom) : max(clearance(farBottom), nearVertical(nearBottom))
        let farSide = fullHeight ? max(farInset, farTop, farBottom) : max(farInset, clearance(farTop), clearance(farBottom))
        let nearSide = camera + max(nearHorizontal(nearTop), nearHorizontal(nearBottom))

        let width = max(0, nativePixels.width - nearSide - farSide)
        let height = max(0, nativePixels.height - top - bottom)
        let rect = CGRect(x: side == .leading ? nearSide : farSide, y: top, width: width, height: height)
        let strip = CGRect(
            x: side == .leading ? 0 : nativePixels.width - camera,
            y: 0,
            width: camera,
            height: nativePixels.height
        )
        return StreamSafeRect(rect: rect, strip: strip, edge: side)
    }

    // a rail column beside the picture leaves it narrower than the safe rect, and Fill would crop the difference
    public func streamSafeSize(screen: StreamScreen?, railBeside: Bool) -> CGSize {
        let safe = safeRect(screen: screen).rect.size
        guard railBeside, isLandscape, scale > 0 else { return safe }
        let camera = StreamCameraInputs(
            leading: leadingInsetPixels / scale,
            trailing: trailingInsetPixels / scale,
            scale: scale,
            screen: screen
        )
        let inputs = StreamPoseInputs(size: CGSize(width: nativePixels.width / scale, height: nativePixels.height / scale), camera: camera)
        let video = StreamPoseResolver.frames(for: .overlay, inputs: inputs, hasRail: true).video
        return CGSize(width: min(safe.width, video.width * scale), height: min(safe.height, video.height * scale))
    }

    // whole screen still keeps a rail column beside the picture unless the rail floats in a camera strip
    public func streamWholeSize(railBeside: Bool) -> CGSize {
        guard railBeside, isLandscape, scale > 0 else { return nativePixels }
        let camera = StreamCameraInputs(
            leading: leadingInsetPixels / scale,
            trailing: trailingInsetPixels / scale,
            scale: scale,
            screen: nil,
            clearsCorners: false
        )
        let inputs = StreamPoseInputs(size: CGSize(width: nativePixels.width / scale, height: nativePixels.height / scale), camera: camera)
        let video = StreamPoseResolver.frames(for: .overlay, inputs: inputs, hasRail: true).video
        return CGSize(width: min(nativePixels.width, video.width * scale), height: min(nativePixels.height, video.height * scale))
    }

    // full height, in from each curved side by the whole corner radius, so only the curve is left black
    private func innerLandscapeSafeRect() -> StreamSafeRect {
        let radius = StreamScreen.inner.cornerRadiusPixels
        let leading = max(leadingInsetPixels, radius)
        let trailing = max(trailingInsetPixels, radius)
        let rect = CGRect(
            x: leading,
            y: topInsetPixels,
            width: max(0, nativePixels.width - leading - trailing),
            height: max(0, nativePixels.height - topInsetPixels - bottomInsetPixels)
        )
        return StreamSafeRect(rect: rect, strip: nil, edge: nil)
    }

    private func barSafeRect(screen: StreamScreen, bigCornersOnTop: Bool) -> StreamSafeRect {
        let radii = screen.cornerRadiiPixels(bigCornersOnTop: bigCornersOnTop)
        let bigRadius = bigCornersOnTop ? max(radii.topLeading, radii.topTrailing) : max(radii.bottomLeading, radii.bottomTrailing)
        let railBand = (StreamRailMetrics.horizontalSize.height + 2 * StreamRailMetrics.stripMargin) * scale
        let height = min(nativePixels.height, max(bigRadius, railBand))
        let pictureHeight = nativePixels.height - height
        let rect = CGRect(x: 0, y: bigCornersOnTop ? height : 0, width: nativePixels.width, height: pictureHeight)
        let strip = CGRect(x: 0, y: bigCornersOnTop ? 0 : pictureHeight, width: nativePixels.width, height: height)
        return StreamSafeRect(rect: rect, strip: strip, edge: bigCornersOnTop ? .top : .bottom)
    }

    public static func cornerClearance(radius: CGFloat) -> CGFloat {
        radius * (1 - 1 / 2.0.squareRoot())
    }

    public func safeAreaPixels(cornerRadiusPixels radius: CGFloat) -> CGSize {
        let clearance = Self.cornerClearance(radius: radius)
        let horizontalLoss = isLandscape
            ? max(leadingInsetPixels, clearance) + max(trailingInsetPixels, clearance)
            : 2 * clearance
        let verticalLoss = max(topInsetPixels, clearance) + max(bottomInsetPixels, clearance)
        return CGSize(
            width: max(0, nativePixels.width - horizontalLoss),
            height: max(0, nativePixels.height - verticalLoss)
        )
    }
}
