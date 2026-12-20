import SwiftUI

extension StreamSceneMetrics {
    init(windowSize: CGSize, safeAreaInsets: EdgeInsets, scale: CGFloat) {
        self.init(
            nativePixels: CGSize(width: windowSize.width * scale, height: windowSize.height * scale),
            leadingInsetPixels: safeAreaInsets.leading * scale,
            trailingInsetPixels: safeAreaInsets.trailing * scale,
            scale: scale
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
