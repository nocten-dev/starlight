import AppKit
import AVFoundation
import CoreGraphics
import SwiftUI

enum MacStreamVideoFrame {
    static func fittedRect(in container: CGSize, videoAspect: CGFloat) -> CGRect {
        guard container.width > 0, container.height > 0, videoAspect > 0 else {
            return .zero
        }
        let containerAspect = container.width / container.height
        let width: CGFloat
        let height: CGFloat
        if containerAspect > videoAspect {
            height = container.height
            width = height * videoAspect
        } else {
            width = container.width
            height = width / videoAspect
        }
        return CGRect(
            x: (container.width - width) / 2,
            y: (container.height - height) / 2,
            width: width,
            height: height
        )
    }
}

final class MacSampleBufferHostView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        configureLayer()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func makeBackingLayer() -> CALayer {
        AVSampleBufferDisplayLayer()
    }

    var displayLayer: AVSampleBufferDisplayLayer {
        if let existing = layer as? AVSampleBufferDisplayLayer {
            return existing
        }
        let created = AVSampleBufferDisplayLayer()
        layer = created
        return created
    }

    private func configureLayer() {
        let target = displayLayer
        target.videoGravity = .resizeAspect
        target.backgroundColor = NSColor.black.cgColor
    }
}

struct MacVideoDisplayView: NSViewRepresentable {
    let onLayerReady: (AVSampleBufferDisplayLayer) -> Void

    func makeNSView(context: Context) -> MacSampleBufferHostView {
        let view = MacSampleBufferHostView(frame: .zero)
        view.displayLayer.videoGravity = .resizeAspect
        onLayerReady(view.displayLayer)
        return view
    }

    func updateNSView(_ nsView: MacSampleBufferHostView, context: Context) {
        nsView.displayLayer.videoGravity = .resizeAspect
        onLayerReady(nsView.displayLayer)
    }
}
