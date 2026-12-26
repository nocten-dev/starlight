import AVFoundation
import GameController
import StarlightCore
import SwiftUI
import UIKit

struct TVVideoLayerView: UIViewControllerRepresentable {
    let scalingMode: VideoScalingMode
    let controllerUserInteractionEnabled: Bool
    let onLayerReady: (AVSampleBufferDisplayLayer?) -> Void
    let onMenuPressed: () -> Void

    func makeUIViewController(context: Context) -> TVStreamHostController {
        let controller = TVStreamHostController()
        controller.onLayerReady = onLayerReady
        controller.onMenuPressed = onMenuPressed
        controller.updateScaling(scalingMode)
        controller.controllerUserInteractionEnabled = controllerUserInteractionEnabled
        return controller
    }

    func updateUIViewController(_ uiViewController: TVStreamHostController, context: Context) {
        uiViewController.onLayerReady = onLayerReady
        uiViewController.onMenuPressed = onMenuPressed
        uiViewController.updateScaling(scalingMode)
        uiViewController.controllerUserInteractionEnabled = controllerUserInteractionEnabled
    }

    static func dismantleUIViewController(_ uiViewController: TVStreamHostController, coordinator: ()) {
        uiViewController.onLayerReady?(nil)
    }
}

final class TVStreamHostController: GCEventViewController {
    var onLayerReady: ((AVSampleBufferDisplayLayer?) -> Void)?
    var onMenuPressed: (() -> Void)?

    private let videoView = TVSampleBufferVideoView()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        videoView.frame = view.bounds
        videoView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(videoView)

        let menuTap = UITapGestureRecognizer(target: self, action: #selector(handleMenuTap))
        menuTap.allowedPressTypes = [NSNumber(value: UIPress.PressType.menu.rawValue)]
        view.addGestureRecognizer(menuTap)

        onLayerReady?(videoView.displayLayer)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        onLayerReady?(videoView.displayLayer)
    }

    func updateScaling(_ mode: VideoScalingMode) {
        videoView.applyScaling(mode)
    }

    @objc private func handleMenuTap() {
        onMenuPressed?()
    }
}

private final class TVSampleBufferVideoView: UIView {
    override class var layerClass: AnyClass {
        AVSampleBufferDisplayLayer.self
    }

    var displayLayer: AVSampleBufferDisplayLayer {
        layer as! AVSampleBufferDisplayLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        displayLayer.backgroundColor = UIColor.black.cgColor
        displayLayer.videoGravity = .resizeAspect
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyScaling(_ mode: VideoScalingMode) {
        switch mode {
        case .fit:
            displayLayer.videoGravity = .resizeAspect
        case .fill:
            displayLayer.videoGravity = .resizeAspectFill
        case .stretch:
            displayLayer.videoGravity = .resize
        }
    }
}
