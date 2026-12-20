import SwiftUI

enum LibraryPoseLayout {
    static func contentHeight(pose: StreamPose, inputs: StreamPoseInputs) -> CGFloat {
        guard pose == .laptop else { return inputs.size.height }
        let bounds = CGRect(origin: .zero, size: inputs.size)
        return StreamPoseResolver.horizontalHalves(bounds: bounds, fold: inputs.fold).top.height
    }
}

struct LibraryPoseContainer<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var hinge: StreamHingeSnapshot?

    var body: some View {
        #if targetEnvironment(macCatalyst)
        content
        #else
        GeometryReader { proxy in
            let inputs = StreamPoseInputs(proxy: proxy, hinge: hinge)
            let pose = StreamPoseResolver.resolve(inputs)
            let height = LibraryPoseLayout.contentHeight(pose: pose, inputs: inputs)
            ZStack(alignment: .top) {
                Color.black.ignoresSafeArea()
                content
                    .frame(width: proxy.size.width, height: height)
                    .clipped()
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
        .ignoresSafeArea()
        .onStreamHingeChange { newHinge in
            hinge = newHinge
        }
        #endif
    }
}
