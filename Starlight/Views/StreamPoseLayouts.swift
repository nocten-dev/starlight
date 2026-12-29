import SwiftUI

enum StreamLayoutRole: Hashable {
    case video
    case hud
    case controls
    case rail
}

private struct StreamLayoutRoleKey: LayoutValueKey {
    static let defaultValue = StreamLayoutRole.video
}

extension View {
    func streamRole(_ role: StreamLayoutRole) -> some View {
        layoutValue(key: StreamLayoutRoleKey.self, value: role)
    }
}

protocol StreamPoseLayout: Layout {
    static var pose: StreamPose { get }
    var fold: StreamFold? { get }
    var hasRail: Bool { get }
    var railFloats: Bool { get }
    var videoAspect: CGFloat { get }
    var hasShoulders: Bool { get }
    var camera: StreamCameraInputs? { get }
    init(fold: StreamFold?, hasRail: Bool, railFloats: Bool, videoAspect: CGFloat, hasShoulders: Bool, camera: StreamCameraInputs?)
}

extension StreamPoseLayout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let inputs = StreamPoseInputs(size: bounds.size, fold: fold, camera: camera)
        let frames = StreamPoseResolver.frames(
            for: Self.pose,
            inputs: inputs,
            hasRail: hasRail,
            railFloats: railFloats,
            videoAspect: videoAspect,
            hasShoulders: hasShoulders
        )
        for subview in subviews {
            let rect: CGRect
            switch subview[StreamLayoutRoleKey.self] {
            case .video, .hud: rect = frames.video
            case .controls: rect = frames.controls
            case .rail: rect = frames.rail ?? .zero
            }
            subview.place(
                at: CGPoint(x: bounds.minX + rect.minX, y: bounds.minY + rect.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(rect.size)
            )
        }
    }
}

struct OverlayPoseLayout: StreamPoseLayout {
    static let pose = StreamPose.overlay
    var fold: StreamFold?
    var hasRail: Bool
    var railFloats: Bool
    var videoAspect: CGFloat
    var hasShoulders: Bool
    var camera: StreamCameraInputs?
}

struct UprightPoseLayout: StreamPoseLayout {
    static let pose = StreamPose.upright
    var fold: StreamFold?
    var hasRail: Bool
    var railFloats: Bool
    var videoAspect: CGFloat
    var hasShoulders: Bool
    var camera: StreamCameraInputs?
}

struct LaptopPoseLayout: StreamPoseLayout {
    static let pose = StreamPose.laptop
    var fold: StreamFold?
    var hasRail: Bool
    var railFloats: Bool
    var videoAspect: CGFloat
    var hasShoulders: Bool
    var camera: StreamCameraInputs?
}

struct BookPoseLayout: StreamPoseLayout {
    static let pose = StreamPose.book
    var fold: StreamFold?
    var hasRail: Bool
    var railFloats: Bool
    var videoAspect: CGFloat
    var hasShoulders: Bool
    var camera: StreamCameraInputs?
}

struct TentPoseLayout: StreamPoseLayout {
    static let pose = StreamPose.tent
    var fold: StreamFold?
    var hasRail: Bool
    var railFloats: Bool
    var videoAspect: CGFloat
    var hasShoulders: Bool
    var camera: StreamCameraInputs?
}

enum StreamPoseLayouts {
    static func make(
        for pose: StreamPose,
        fold: StreamFold?,
        hasRail: Bool,
        railFloats: Bool = false,
        videoAspect: CGFloat,
        hasShoulders: Bool = true,
        camera: StreamCameraInputs? = nil
    ) -> AnyLayout {
        switch pose {
        case .overlay: AnyLayout(OverlayPoseLayout(fold: fold, hasRail: hasRail, railFloats: railFloats, videoAspect: videoAspect, hasShoulders: hasShoulders, camera: camera))
        case .upright: AnyLayout(UprightPoseLayout(fold: fold, hasRail: hasRail, railFloats: railFloats, videoAspect: videoAspect, hasShoulders: hasShoulders, camera: camera))
        case .laptop: AnyLayout(LaptopPoseLayout(fold: fold, hasRail: hasRail, railFloats: railFloats, videoAspect: videoAspect, hasShoulders: hasShoulders, camera: camera))
        case .book: AnyLayout(BookPoseLayout(fold: fold, hasRail: hasRail, railFloats: railFloats, videoAspect: videoAspect, hasShoulders: hasShoulders, camera: camera))
        case .tent: AnyLayout(TentPoseLayout(fold: fold, hasRail: hasRail, railFloats: railFloats, videoAspect: videoAspect, hasShoulders: hasShoulders, camera: camera))
        }
    }
}
