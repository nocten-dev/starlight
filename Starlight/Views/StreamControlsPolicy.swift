import CoreGraphics

enum StreamControlsPolicy {
    static func gamepadLevel(
        pose: StreamPose,
        setting: OnScreenControlsLevel,
        streaming: Bool,
        controllerCount: Int
    ) -> OnScreenControlsLevel? {
        guard streaming else { return nil }
        switch pose {
        case .overlay:
            return overlayLevel(setting: setting, controllerCount: controllerCount)
        case .tent:
            return nil
        case .upright, .laptop, .book:
            guard controllerCount == 0 else { return nil }
            return setting == .simple ? .simple : .full
        }
    }

    static func showsRail(
        pose: StreamPose,
        mode: StreamRailMode = .autoHide,
        railState: StreamRailDisplayState,
        overlayRevealed: Bool
    ) -> Bool {
        guard railState != .hidden, mode != .off else { return false }
        switch mode {
        case .off:
            return false
        case .always:
            return true
        case .autoHide:
            return pose != .tent || overlayRevealed
        }
    }

    private static func overlayLevel(setting: OnScreenControlsLevel, controllerCount: Int) -> OnScreenControlsLevel? {
        switch setting {
        case .off: return nil
        case .auto: return controllerCount == 0 ? .auto : nil
        case .simple, .full: return setting
        }
    }
}

enum StreamRestartPolicy {
    static let fillThreshold: CGFloat = 0.94

    static func offersRestart(currentWidth: Int, currentHeight: Int, targetWidth: Int, targetHeight: Int) -> Bool {
        guard currentWidth > 0, currentHeight > 0, targetWidth > 0, targetHeight > 0 else { return false }
        guard currentWidth != targetWidth || currentHeight != targetHeight else { return false }
        let current = CGFloat(currentWidth) / CGFloat(currentHeight)
        let target = CGFloat(targetWidth) / CGFloat(targetHeight)
        return min(current, target) / max(current, target) < fillThreshold
    }
}
