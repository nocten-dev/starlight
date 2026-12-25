import CoreGraphics

public enum StreamRestartPolicy {
    public static let fillThreshold: CGFloat = 0.94

    public static func offersRestart(currentWidth: Int, currentHeight: Int, targetWidth: Int, targetHeight: Int) -> Bool {
        guard currentWidth > 0, currentHeight > 0, targetWidth > 0, targetHeight > 0 else { return false }
        guard currentWidth != targetWidth || currentHeight != targetHeight else { return false }
        let current = CGFloat(currentWidth) / CGFloat(currentHeight)
        let target = CGFloat(targetWidth) / CGFloat(targetHeight)
        return min(current, target) / max(current, target) < fillThreshold
    }
}
