import SwiftUI
import UIKit

extension Notification.Name {
    static let streamSceneDidTransition = Notification.Name("starlight.streamSceneDidTransition")
    static let streamInputCaptureDidChange = Notification.Name("starlight.streamInputCaptureDidChange")
}

struct SceneOrientationProbe: UIViewRepresentable {
    var onChange: (UIInterfaceOrientation) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView(frame: .zero)
        view.isUserInteractionEnabled = false
        view.onChange = onChange
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        uiView.onChange = onChange
    }

    static func dismantleUIView(_ uiView: ProbeView, coordinator: ()) {
        uiView.unbind()
    }

    final class ProbeView: UIView {
        var onChange: (UIInterfaceOrientation) -> Void = { _ in }
        private var observation: NSKeyValueObservation?
        private var transitionObserver: NSObjectProtocol?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            unbind()
            guard let scene = window?.windowScene else { return }
            report(scene)
            observation = scene.observe(\.effectiveGeometry, options: [.new]) { [weak self] scene, _ in
                DispatchQueue.main.async { self?.report(scene) }
            }
            transitionObserver = NotificationCenter.default.addObserver(
                forName: .streamSceneDidTransition,
                object: scene,
                queue: .main
            ) { [weak self, weak scene] _ in
                MainActor.assumeIsolated {
                    guard let scene else { return }
                    self?.report(scene)
                }
            }
        }

        func unbind() {
            observation?.invalidate()
            observation = nil
            if let transitionObserver {
                NotificationCenter.default.removeObserver(transitionObserver)
            }
            transitionObserver = nil
        }

        private func report(_ scene: UIWindowScene) {
            onChange(scene.effectiveGeometry.interfaceOrientation)
        }
    }
}
