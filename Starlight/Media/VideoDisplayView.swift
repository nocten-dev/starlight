import AVFoundation
import SwiftUI
import UIKit

final class SampleBufferHostView: UIView {
    override class var layerClass: AnyClass {
        AVSampleBufferDisplayLayer.self
    }

    var displayLayer: AVSampleBufferDisplayLayer {
        layer as! AVSampleBufferDisplayLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        displayLayer.videoGravity = .resizeAspectFill
        displayLayer.backgroundColor = UIColor.black.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}

struct VideoDisplayView: UIViewRepresentable {
    var scalingMode: VideoScalingMode = .fill
    let onLayerReady: (AVSampleBufferDisplayLayer) -> Void

    func makeUIView(context: Context) -> SampleBufferHostView {
        let view = SampleBufferHostView(frame: .zero)
        view.displayLayer.videoGravity = gravity(for: scalingMode)
        onLayerReady(view.displayLayer)
        return view
    }

    func updateUIView(_ uiView: SampleBufferHostView, context: Context) {
        uiView.displayLayer.videoGravity = gravity(for: scalingMode)
        onLayerReady(uiView.displayLayer)
    }

    private func gravity(for mode: VideoScalingMode) -> AVLayerVideoGravity {
        switch mode {
        case .fill: return .resizeAspectFill
        case .fit: return .resizeAspect
        case .stretch: return .resize
        }
    }
}
