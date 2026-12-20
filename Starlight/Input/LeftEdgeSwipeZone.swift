import SwiftUI
import UIKit

struct LeftEdgeSwipeZone: UIViewRepresentable {
    var onSwipe: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSwipe: onSwipe)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        let recognizer = UIScreenEdgePanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handle(_:))
        )
        recognizer.edges = .left
        view.addGestureRecognizer(recognizer)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onSwipe = onSwipe
    }

    final class Coordinator: NSObject {
        var onSwipe: () -> Void

        init(onSwipe: @escaping () -> Void) {
            self.onSwipe = onSwipe
        }

        @objc func handle(_ gesture: UIScreenEdgePanGestureRecognizer) {
            guard gesture.state == .ended, gesture.translation(in: gesture.view).x > 80 else { return }
            onSwipe()
        }
    }
}
