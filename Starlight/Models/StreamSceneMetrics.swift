import SwiftUI

enum StreamScreen: String, CaseIterable, Identifiable, Sendable {
    case outer
    case inner

    var id: String { rawValue }

    var title: String {
        switch self {
        case .outer: return "Outer Screen"
        case .inner: return "Inner Screen"
        }
    }

    var panelPixels: CGSize {
        switch self {
        case .outer: return CGSize(width: 1398, height: 2034)
        case .inner: return CGSize(width: 2007, height: 2853)
        }
    }

    // corner radii come from the iPhone Duo device profile in CoreSimulator (capabilities.plist, displays[].cornerRadius*, in points, at 3x): the outer panel has 59 on its two right corners and 8 on its two left corners in native portrait, the inner panel 55 on all four. the camera is on the native top edge of the outer panel, so with the camera on the leading side the 59pt corners are the two top ones and with it on the trailing side the two bottom ones. the landscape side insets are not in the profile, so they were measured on the Duo simulator from the stream view's safeAreaInsets: the outer panel has 84pt on the camera side and 0 on the other (the side flips with the orientation), the inner panel has none in landscape.
    var cornerRadiusPixels: CGFloat {
        switch self {
        case .outer: return 59 * 3
        case .inner: return 55 * 3
        }
    }

    func cornerRadiiPixels(cameraOnLeading: Bool) -> StreamCornerRadii {
        switch self {
        case .outer:
            let big: CGFloat = 59 * 3
            let small: CGFloat = 8 * 3
            return cameraOnLeading
                ? StreamCornerRadii(topLeading: big, topTrailing: big, bottomLeading: small, bottomTrailing: small)
                : StreamCornerRadii(topLeading: small, topTrailing: small, bottomLeading: big, bottomTrailing: big)
        case .inner:
            let radius: CGFloat = 55 * 3
            return StreamCornerRadii(topLeading: radius, topTrailing: radius, bottomLeading: radius, bottomTrailing: radius)
        }
    }

    var landscapeSideInsetsPixels: (camera: CGFloat, opposite: CGFloat) {
        switch self {
        case .outer: return (84 * 3, 0)
        case .inner: return (0, 0)
        }
    }

    var tableMetrics: StreamSceneMetrics {
        let sides = landscapeSideInsetsPixels
        return StreamSceneMetrics(
            nativePixels: CGSize(width: panelPixels.height, height: panelPixels.width),
            leadingInsetPixels: sides.camera,
            trailingInsetPixels: sides.opposite
        )
    }

    func accepts(_ metrics: StreamSceneMetrics) -> Bool {
        let panel = tableMetrics.nativePixels
        return metrics.isLandscape
            && abs(metrics.nativePixels.width - panel.width) <= 4
            && abs(metrics.nativePixels.height - panel.height) <= 4
    }

    static func classify(nativePixels: CGSize) -> StreamScreen {
        let longSide = max(nativePixels.width, nativePixels.height)
        let midpoint = (outer.panelPixels.height + inner.panelPixels.height) / 2
        return longSide >= midpoint ? .inner : .outer
    }
}

struct StreamScreenSizes: Equatable, Sendable {
    let native: CGSize
    let safeArea: CGSize

    init(screen: StreamScreen, seen: StreamSceneMetrics?) {
        native = screen.panelPixels
        safeArea = (seen ?? screen.tableMetrics).safeRect(screen: screen).rect.size
    }

    init(native: CGSize, safeArea: CGSize) {
        self.native = native
        self.safeArea = safeArea
    }
}

struct StreamCornerRadii: Equatable, Sendable {
    var topLeading: CGFloat = 0
    var topTrailing: CGFloat = 0
    var bottomLeading: CGFloat = 0
    var bottomTrailing: CGFloat = 0
}

enum StreamCameraSide: Equatable, Sendable {
    case leading
    case trailing
}

struct StreamSafeRect: Equatable, Sendable {
    var rect: CGRect
    var cameraStrip: CGRect?
    var cameraSide: StreamCameraSide?
}

struct StreamSceneMetrics: Equatable, Sendable, Codable {
    let nativePixels: CGSize
    let leadingInsetPixels: CGFloat
    let trailingInsetPixels: CGFloat
    let scale: CGFloat

    var isLandscape: Bool { nativePixels.width >= nativePixels.height }

    init(nativePixels: CGSize, leadingInsetPixels: CGFloat, trailingInsetPixels: CGFloat, scale: CGFloat = 3) {
        self.nativePixels = nativePixels
        self.leadingInsetPixels = leadingInsetPixels
        self.trailingInsetPixels = trailingInsetPixels
        self.scale = scale
    }

    init(windowSize: CGSize, safeAreaInsets: EdgeInsets, scale: CGFloat) {
        nativePixels = CGSize(width: windowSize.width * scale, height: windowSize.height * scale)
        leadingInsetPixels = safeAreaInsets.leading * scale
        trailingInsetPixels = safeAreaInsets.trailing * scale
        self.scale = scale
    }

    private enum CodingKeys: String, CodingKey {
        case nativePixels, leadingInsetPixels, trailingInsetPixels, scale
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        nativePixels = try values.decode(CGSize.self, forKey: .nativePixels)
        leadingInsetPixels = try values.decode(CGFloat.self, forKey: .leadingInsetPixels)
        trailingInsetPixels = try values.decode(CGFloat.self, forKey: .trailingInsetPixels)
        scale = try values.decodeIfPresent(CGFloat.self, forKey: .scale) ?? 3
    }

    var railWidthPixels: CGFloat { StreamRailMetrics.width * scale }

    func safeRect(screen: StreamScreen?) -> StreamSafeRect {
        let camera = max(leadingInsetPixels, trailingInsetPixels)
        guard isLandscape, camera >= railWidthPixels else {
            let size = safeAreaPixels(cornerRadiusPixels: screen?.cornerRadiusPixels ?? 0)
            let origin = CGPoint(x: (nativePixels.width - size.width) / 2, y: (nativePixels.height - size.height) / 2)
            return StreamSafeRect(rect: CGRect(origin: origin, size: size), cameraStrip: nil, cameraSide: nil)
        }

        let side: StreamCameraSide = leadingInsetPixels > trailingInsetPixels ? .leading : .trailing
        let radii = screen?.cornerRadiiPixels(cameraOnLeading: side == .leading) ?? StreamCornerRadii()
        let nearTop = side == .leading ? radii.topLeading : radii.topTrailing
        let nearBottom = side == .leading ? radii.bottomLeading : radii.bottomTrailing
        let farTop = side == .leading ? radii.topTrailing : radii.topLeading
        let farBottom = side == .leading ? radii.bottomTrailing : radii.bottomLeading
        let farInset = side == .leading ? trailingInsetPixels : leadingInsetPixels

        func clearance(_ radius: CGFloat) -> CGFloat { Self.cornerClearance(radius: radius) }
        func nearVertical(_ radius: CGFloat) -> CGFloat { radius <= camera ? 0 : clearance(radius) }
        func nearHorizontal(_ radius: CGFloat) -> CGFloat { radius <= camera ? 0 : max(0, clearance(radius) - camera) }

        let top = max(clearance(farTop), nearVertical(nearTop))
        let bottom = max(clearance(farBottom), nearVertical(nearBottom))
        let farSide = max(farInset, clearance(farTop), clearance(farBottom))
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
        return StreamSafeRect(rect: rect, cameraStrip: strip, cameraSide: side)
    }

    static func cornerClearance(radius: CGFloat) -> CGFloat {
        radius * (1 - 1 / 2.0.squareRoot())
    }

    func safeAreaPixels(cornerRadiusPixels radius: CGFloat) -> CGSize {
        let clearance = Self.cornerClearance(radius: radius)
        let horizontalLoss = isLandscape
            ? max(leadingInsetPixels, clearance) + max(trailingInsetPixels, clearance)
            : 2 * clearance
        return CGSize(
            width: max(0, nativePixels.width - horizontalLoss),
            height: max(0, nativePixels.height - 2 * clearance)
        )
    }

    init(sizeInsideSafeArea size: CGSize, safeAreaInsets: EdgeInsets, scale: CGFloat) {
        let window = CGSize(
            width: size.width + safeAreaInsets.leading + safeAreaInsets.trailing,
            height: size.height + safeAreaInsets.top + safeAreaInsets.bottom
        )
        self.init(windowSize: window, safeAreaInsets: safeAreaInsets, scale: scale)
    }
}
