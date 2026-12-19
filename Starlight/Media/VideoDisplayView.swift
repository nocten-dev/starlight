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
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}

struct VideoDisplayView: UIViewRepresentable {
    let onLayerReady: (AVSampleBufferDisplayLayer) -> Void

    func makeUIView(context: Context) -> SampleBufferHostView {
        let view = SampleBufferHostView(frame: .zero)
        onLayerReady(view.displayLayer)
        return view
    }

    func updateUIView(_ uiView: SampleBufferHostView, context: Context) {
        onLayerReady(uiView.displayLayer)
    }
}
