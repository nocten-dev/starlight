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

    // corner radii come from the iPhone Duo device profile in CoreSimulator (capabilities.plist, displays[].cornerRadius*, in points, at 3x). the outer panel has 59 on the right corners and 8 on the left, so the larger one is used because the rotation decides which side is which. the landscape side insets are not in the profile, so they were measured on the Duo simulator (safeAreaInsets of the root view in landscape): 84pt on the camera side and 0 on the other side, on both panels.
    var cornerRadiusPixels: CGFloat {
        switch self {
        case .outer: return 59 * 3
        case .inner: return 55 * 3
        }
    }

    var landscapeSideInsetsPixels: (camera: CGFloat, opposite: CGFloat) {
        switch self {
        case .outer: return (84 * 3, 0)
        case .inner: return (84 * 3, 0)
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
        safeArea = (seen ?? screen.tableMetrics).safeAreaPixels(cornerRadiusPixels: screen.cornerRadiusPixels)
    }

    init(native: CGSize, safeArea: CGSize) {
        self.native = native
        self.safeArea = safeArea
    }
}

struct StreamSceneMetrics: Equatable, Sendable, Codable {
    let nativePixels: CGSize
    let leadingInsetPixels: CGFloat
    let trailingInsetPixels: CGFloat

    var isLandscape: Bool { nativePixels.width >= nativePixels.height }

    init(nativePixels: CGSize, leadingInsetPixels: CGFloat, trailingInsetPixels: CGFloat) {
        self.nativePixels = nativePixels
        self.leadingInsetPixels = leadingInsetPixels
        self.trailingInsetPixels = trailingInsetPixels
    }

    init(windowSize: CGSize, safeAreaInsets: EdgeInsets, scale: CGFloat) {
        nativePixels = CGSize(width: windowSize.width * scale, height: windowSize.height * scale)
        leadingInsetPixels = safeAreaInsets.leading * scale
        trailingInsetPixels = safeAreaInsets.trailing * scale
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
