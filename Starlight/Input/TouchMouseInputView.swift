import SwiftUI
import UIKit

struct TouchMouseInputView: UIViewRepresentable {
    var isEnabled: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true

        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.numberOfTouchesRequired = 1

        let twoFingerTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTwoFingerTap(_:)))
        twoFingerTap.numberOfTapsRequired = 1
        twoFingerTap.numberOfTouchesRequired = 2

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.minimumNumberOfTouches = 1
        pan.maximumNumberOfTouches = 1

        singleTap.require(toFail: twoFingerTap)
        singleTap.require(toFail: pan)

        view.addGestureRecognizer(singleTap)
        view.addGestureRecognizer(twoFingerTap)
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        uiView.isUserInteractionEnabled = isEnabled
        context.coordinator.isEnabled = isEnabled
    }

    @MainActor
    final class Coordinator: NSObject {
        var isEnabled = true
        private var lastTranslation: CGPoint = .zero
        private var remainderX: CGFloat = 0
        private var remainderY: CGFloat = 0

        @objc func handleSingleTap(_ gesture: UITapGestureRecognizer) {
            guard isEnabled, gesture.state == .ended else { return }
            sendClick(button: BUTTON_LEFT)
        }

        @objc func handleTwoFingerTap(_ gesture: UITapGestureRecognizer) {
            guard isEnabled, gesture.state == .ended else { return }
            sendClick(button: BUTTON_RIGHT)
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard isEnabled else { return }
            switch gesture.state {
            case .began:
                lastTranslation = .zero
                remainderX = 0
                remainderY = 0
            case .changed:
                let translation = gesture.translation(in: gesture.view)
                let sensitivity: CGFloat = 1.5
                let deltaX = (translation.x - lastTranslation.x) * sensitivity + remainderX
                let deltaY = (translation.y - lastTranslation.y) * sensitivity + remainderY
                lastTranslation = translation

                let moveX = Int16(clamping: Int(deltaX.rounded(.towardZero)))
                let moveY = Int16(clamping: Int(deltaY.rounded(.towardZero)))
                remainderX = deltaX - CGFloat(moveX)
                remainderY = deltaY - CGFloat(moveY)

                if moveX != 0 || moveY != 0 {
                    LiSendMouseMoveEvent(moveX, moveY)
                }
            case .ended, .cancelled, .failed:
                lastTranslation = .zero
                remainderX = 0
                remainderY = 0
            default:
                break
            }
        }

        private func sendClick(button: Int32) {
            LiSendMouseButtonEvent(CChar(BUTTON_ACTION_PRESS), button)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), button)
            }
        }
    }
}
