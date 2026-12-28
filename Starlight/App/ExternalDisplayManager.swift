import SwiftUI
import UIKit

/// Reports the real screen metrics of a mounted external display view so the stream uses the monitor's resolution and HDR.
struct ExternalDisplayMetricsObserver: UIViewRepresentable {
    let onMetrics: (ExternalDisplayDescriptor) -> Void

    func makeUIView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onMetrics = onMetrics
        return view
    }

    func updateUIView(_ uiView: ObserverView, context: Context) {
        uiView.onMetrics = onMetrics
        uiView.reportMetrics()
    }

    final class ObserverView: UIView {
        var onMetrics: ((ExternalDisplayDescriptor) -> Void)?
        private var lastReported: ExternalDisplayDescriptor?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            reportMetrics()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            reportMetrics()
        }

        func reportMetrics() {
            guard let scene = window?.windowScene else { return }
            let screen = scene.screen
            let bounds = screen.bounds
            let scale = max(screen.scale, 1)
            let pixelSize = CGSize(
                width: (bounds.width * scale).rounded(),
                height: (bounds.height * scale).rounded()
            )
            guard pixelSize.width > 0, pixelSize.height > 0 else { return }
            let descriptor = ExternalDisplayDescriptor(
                isExternalNonInteractiveRole: true,
                isMirroring: screen.mirrored != nil,
                pixelSize: pixelSize,
                scale: scale,
                maxFPS: max(60, screen.maximumFramesPerSecond),
                supportsHDR: screen.potentialEDRHeadroom > 1.0
            )
            if descriptor != lastReported {
                lastReported = descriptor
                onMetrics?(descriptor)
            }
        }
    }
}


