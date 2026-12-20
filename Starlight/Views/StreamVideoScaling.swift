enum StreamVideoScaling {
    static func effective(
        pose: StreamPose,
        setting: VideoScalingMode,
        isMac: Bool = StreamControlsPolicy.isMacEnvironment
    ) -> VideoScalingMode {
        if isMac { return .fit }
        switch pose {
        case .upright, .laptop, .book: return .fit
        case .overlay, .tent: return setting
        }
    }
}
