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

    static func classify(nativePixels: CGSize) -> StreamScreen {
        let longSide = max(nativePixels.width, nativePixels.height)
        let midpoint = (outer.panelPixels.height + inner.panelPixels.height) / 2
        return longSide >= midpoint ? .inner : .outer
    }
}

struct StreamScreenSizes: Equatable, Sendable {
    let native: CGSize
    let safeArea: CGSize?

    init(screen: StreamScreen, seen: StreamSceneMetrics?) {
        native = screen.panelPixels
        safeArea = seen?.safeAreaPixels
    }

    init(native: CGSize, safeArea: CGSize) {
        self.native = native
        self.safeArea = safeArea
    }
}

struct StreamSceneMetrics: Equatable, Sendable {
    let nativePixels: CGSize
    let safeAreaPixels: CGSize

    init(windowSize: CGSize, safeAreaInsets: EdgeInsets, scale: CGFloat) {
        nativePixels = CGSize(width: windowSize.width * scale, height: windowSize.height * scale)
        safeAreaPixels = CGSize(
            width: max(0, windowSize.width - safeAreaInsets.leading - safeAreaInsets.trailing) * scale,
            height: max(0, windowSize.height - safeAreaInsets.top - safeAreaInsets.bottom) * scale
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
