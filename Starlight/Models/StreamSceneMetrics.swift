import SwiftUI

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
