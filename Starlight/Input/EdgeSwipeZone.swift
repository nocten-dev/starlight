import SwiftUI
import UIKit

struct EdgeSwipeZone: UIViewRepresentable {
    var edge: UIRectEdge = .left
    var distance: CGFloat = 80
    var onSwipe: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(edge: edge, distance: distance, onSwipe: onSwipe)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        let recognizer = UIScreenEdgePanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handle(_:))
        )
        recognizer.edges = edge
        view.addGestureRecognizer(recognizer)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onSwipe = onSwipe
    }

    final class Coordinator: NSObject {
        let edge: UIRectEdge
        let distance: CGFloat
        var onSwipe: () -> Void

        init(edge: UIRectEdge, distance: CGFloat, onSwipe: @escaping () -> Void) {
            self.edge = edge
            self.distance = distance
            self.onSwipe = onSwipe
        }

        @objc func handle(_ gesture: UIScreenEdgePanGestureRecognizer) {
            guard gesture.state == .ended else { return }
            let x = gesture.translation(in: gesture.view).x
            guard edge == .right ? x < -distance : x > distance else { return }
            onSwipe()
        }
    }
}
