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

    static func showsRail(mode: StreamRailMode = .autoHide, railState: StreamRailDisplayState) -> Bool {
        railState != .hidden && mode != .off
    }

    // poses where the picture is the whole screen float the rail over it and tuck it away, the deck poses keep it in their spare space
    static func railFloats(pose: StreamPose, mode: StreamRailMode) -> Bool {
        guard mode == .autoHide else { return false }
        switch pose {
        case .overlay, .tent: return true
        case .upright, .laptop, .book: return false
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
