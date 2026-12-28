import CoreGraphics

public enum OnScreenControlsMetrics {
    public static let deckReferenceSize = CGSize(width: 320, height: 330)
    public static let deckPadding: CGFloat = 16
    public static let buttonSize: CGFloat = 44
    public static let shoulderButtonSpacing: CGFloat = 10

    public static func overlayScale(for size: CGSize) -> CGFloat {
        size.height < 520 ? 0.8 : 1
    }

    public static func deckScale(for size: CGSize) -> CGFloat {
        let fit = min(size.width / deckReferenceSize.width, size.height / deckReferenceSize.height)
        return min(max(fit, 0.75), 1.5)
    }

    public static func portraitShoulderPairFrames(in controls: CGRect) -> (left: CGRect, right: CGRect) {
        let scale = deckScale(for: controls.size)
        let pad = deckPadding * scale
        let button = buttonSize * scale
        let spacing = shoulderButtonSpacing * scale
        let pairWidth = 2 * button + spacing
        let y = controls.minY + pad
        let left = CGRect(x: controls.minX + pad, y: y, width: pairWidth, height: button)
        let right = CGRect(x: controls.maxX - pad - pairWidth, y: y, width: pairWidth, height: button)
        return (left, right)
    }

    public static func portraitShoulderGap(in controls: CGRect) -> CGRect {
        let (left, right) = portraitShoulderPairFrames(in: controls)
        let width = max(0, right.minX - left.maxX)
        return CGRect(x: left.maxX, y: left.minY, width: width, height: left.height)
    }
}
