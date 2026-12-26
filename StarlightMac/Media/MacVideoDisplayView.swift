import AppKit
import AVFoundation
import CoreGraphics
import StarlightCore
import SwiftUI

enum MacStreamVideoFrame {
    static func videoGravity(for scalingMode: VideoScalingMode) -> AVLayerVideoGravity {
        switch scalingMode {
        case .fit: return .resizeAspect
        case .fill: return .resizeAspectFill
        case .stretch: return .resize
        }
    }

    static func drawnRect(
        in container: CGSize,
        videoAspect: CGFloat,
        scalingMode: VideoScalingMode
    ) -> CGRect {
        guard container.width > 0, container.height > 0, videoAspect > 0 else {
            return .zero
        }
        switch scalingMode {
        case .stretch:
            return CGRect(origin: .zero, size: container)
        case .fit:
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
        case .fill:
            let containerAspect = container.width / container.height
            let width: CGFloat
            let height: CGFloat
            if containerAspect > videoAspect {
                width = container.width
                height = width / videoAspect
            } else {
                height = container.height
                width = height * videoAspect
            }
            return CGRect(
                x: (container.width - width) / 2,
                y: (container.height - height) / 2,
                width: width,
                height: height
            )
        }
    }

    static func fittedRect(in container: CGSize, videoAspect: CGFloat) -> CGRect {
        drawnRect(in: container, videoAspect: videoAspect, scalingMode: .fit)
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
    var scalingMode: VideoScalingMode = .fit
    let onLayerReady: (AVSampleBufferDisplayLayer) -> Void

    func makeNSView(context: Context) -> MacSampleBufferHostView {
        let view = MacSampleBufferHostView(frame: .zero)
        view.displayLayer.videoGravity = MacStreamVideoFrame.videoGravity(for: scalingMode)
        onLayerReady(view.displayLayer)
        return view
    }

    func updateNSView(_ nsView: MacSampleBufferHostView, context: Context) {
        nsView.displayLayer.videoGravity = MacStreamVideoFrame.videoGravity(for: scalingMode)
        onLayerReady(nsView.displayLayer)
    }
}
