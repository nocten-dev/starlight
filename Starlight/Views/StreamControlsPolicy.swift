enum StreamControlsPolicy {
    static func gamepadLevel(
        pose: StreamPose,
        setting: OnScreenControlsLevel,
        streaming: Bool,
        controllerCount: Int,
        overlayRevealed: Bool = false
    ) -> OnScreenControlsLevel? {
        guard streaming else { return nil }
        switch pose {
        case .overlay:
            return overlayLevel(setting: setting, controllerCount: controllerCount)
        case .tent:
            guard overlayRevealed else { return nil }
            return overlayLevel(setting: setting, controllerCount: controllerCount)
        case .upright, .laptop, .book:
            guard controllerCount == 0 else { return nil }
            return setting == .simple ? .simple : .full
        }
    }

    static func showsRail(pose: StreamPose, railState: StreamRailDisplayState, overlayRevealed: Bool) -> Bool {
        guard railState != .hidden else { return false }
        return pose != .tent || overlayRevealed
    }

    private static func overlayLevel(setting: OnScreenControlsLevel, controllerCount: Int) -> OnScreenControlsLevel? {
        switch setting {
        case .off: return nil
        case .auto: return controllerCount == 0 ? .auto : nil
        case .simple, .full: return setting
        }
    }
}
