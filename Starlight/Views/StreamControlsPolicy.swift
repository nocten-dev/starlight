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
            switch setting {
            case .off: return nil
            case .auto: return controllerCount == 0 ? .auto : nil
            case .simple, .full: return setting
            }
        case .tent:
            return nil
        case .upright, .laptop, .book:
            guard controllerCount == 0 else { return nil }
            return setting == .simple ? .simple : .full
        }
    }
}
