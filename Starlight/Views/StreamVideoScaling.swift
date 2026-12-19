enum StreamVideoScaling {
    static func effective(pose: StreamPose, setting: VideoScalingMode) -> VideoScalingMode {
        switch pose {
        case .upright, .laptop, .book: return .fit
        case .overlay, .tent: return setting
        }
    }
}
