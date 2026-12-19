import SwiftUI
import UIKit

struct TouchMouseInputView: UIViewRepresentable {
    var isEnabled: Bool
    var touchMode: TouchInputMode
    var onEdgeSwipeDisconnect: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(touchMode: touchMode, onEdgeSwipeDisconnect: onEdgeSwipeDisconnect)
    }

    func makeUIView(context: Context) -> DirectTouchSurfaceView {
        let view = DirectTouchSurfaceView(frame: .zero)
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        view.coordinator = context.coordinator

        let edgeSwipe = UIScreenEdgePanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleLeftEdgeSwipe(_:))
        )
        edgeSwipe.edges = .left

        let singleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleSingleTap(_:))
        )
        singleTap.numberOfTapsRequired = 1
        singleTap.numberOfTouchesRequired = 1

        let twoFingerTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTwoFingerTap(_:))
        )
        twoFingerTap.numberOfTapsRequired = 1
        twoFingerTap.numberOfTouchesRequired = 2

        let oneFingerPan = UIPanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleOneFingerPan(_:))
        )
        oneFingerPan.minimumNumberOfTouches = 1
        oneFingerPan.maximumNumberOfTouches = 1

        let twoFingerScroll = UIPanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTwoFingerScroll(_:))
        )
        twoFingerScroll.minimumNumberOfTouches = 2
        twoFingerScroll.maximumNumberOfTouches = 2

        oneFingerPan.require(toFail: edgeSwipe)
        singleTap.require(toFail: twoFingerTap)
        singleTap.require(toFail: oneFingerPan)
        singleTap.require(toFail: edgeSwipe)

        view.addGestureRecognizer(edgeSwipe)
        view.addGestureRecognizer(singleTap)
        view.addGestureRecognizer(twoFingerTap)
        view.addGestureRecognizer(oneFingerPan)
        view.addGestureRecognizer(twoFingerScroll)
        return view
    }

    func updateUIView(_ uiView: DirectTouchSurfaceView, context: Context) {
        uiView.isUserInteractionEnabled = isEnabled
        context.coordinator.isEnabled = isEnabled
        context.coordinator.touchMode = touchMode
        context.coordinator.onEdgeSwipeDisconnect = onEdgeSwipeDisconnect
    }

    final class DirectTouchSurfaceView: UIView {
        weak var coordinator: Coordinator?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesBegan(touches, with: event)
            guard let coordinator, coordinator.isEnabled, coordinator.touchMode == .direct,
                  touches.count == 1, (event?.allTouches?.count ?? 1) == 1,
                  let touch = touches.first else {
                return
            }
            let pt = touch.location(in: self)
            // Avoid interfering with the left-edge disconnect gesture.
            guard pt.x > 24 else { return }
            coordinator.sendAbsolutePosition(point: pt, in: bounds.size)
            LiSendMouseButtonEvent(CChar(BUTTON_ACTION_PRESS), BUTTON_LEFT)
            coordinator.directLeftMouseDown = true
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesMoved(touches, with: event)
            guard let coordinator, coordinator.isEnabled, coordinator.touchMode == .direct,
                  coordinator.directLeftMouseDown, let touch = touches.first else {
                return
            }
            coordinator.sendAbsolutePosition(point: touch.location(in: self), in: bounds.size)
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesEnded(touches, with: event)
            releaseDirectMouseIfNeeded()
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesCancelled(touches, with: event)
            releaseDirectMouseIfNeeded()
        }

        private func releaseDirectMouseIfNeeded() {
            guard let coordinator, coordinator.directLeftMouseDown else { return }
            coordinator.directLeftMouseDown = false
            LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), BUTTON_LEFT)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var isEnabled = true
        var touchMode: TouchInputMode
        var onEdgeSwipeDisconnect: () -> Void
        var directLeftMouseDown = false

        private var lastPanTranslation: CGPoint = .zero
        private var remainderX: CGFloat = 0
        private var remainderY: CGFloat = 0
        private var lastScrollTranslation: CGPoint = .zero

        init(touchMode: TouchInputMode, onEdgeSwipeDisconnect: @escaping () -> Void) {
            self.touchMode = touchMode
            self.onEdgeSwipeDisconnect = onEdgeSwipeDisconnect
        }

        func sendAbsolutePosition(point: CGPoint, in size: CGSize) {
            guard size.width > 1, size.height > 1 else { return }
            let clampedX = max(0, min(size.width, point.x))
            let clampedY = max(0, min(size.height, point.y))
            LiSendMousePositionEvent(
                Int16(clamping: Int(clampedX.rounded())),
                Int16(clamping: Int(clampedY.rounded())),
                Int16(clamping: Int(size.width.rounded())),
                Int16(clamping: Int(size.height.rounded()))
            )
        }

        @objc func handleLeftEdgeSwipe(_ gesture: UIScreenEdgePanGestureRecognizer) {
            guard isEnabled, gesture.state == .ended else { return }
            let translation = gesture.translation(in: gesture.view)
            if translation.x > 80 {
                onEdgeSwipeDisconnect()
            }
        }

        @objc func handleSingleTap(_ gesture: UITapGestureRecognizer) {
            guard isEnabled, gesture.state == .ended else { return }
            if touchMode == .direct, let view = gesture.view {
                sendAbsolutePosition(point: gesture.location(in: view), in: view.bounds.size)
            }
            sendClick(button: BUTTON_LEFT)
        }

        @objc func handleTwoFingerTap(_ gesture: UITapGestureRecognizer) {
            guard isEnabled, gesture.state == .ended else { return }
            if touchMode == .direct, let view = gesture.view {
                sendAbsolutePosition(point: gesture.location(in: view), in: view.bounds.size)
            }
            sendClick(button: BUTTON_RIGHT)
        }

        @objc func handleOneFingerPan(_ gesture: UIPanGestureRecognizer) {
            guard isEnabled, touchMode == .trackpad else { return }
            switch gesture.state {
            case .began:
                lastPanTranslation = .zero
                remainderX = 0
                remainderY = 0
            case .changed:
                let translation = gesture.translation(in: gesture.view)
                let sensitivity: CGFloat = 1.5
                let deltaX = (translation.x - lastPanTranslation.x) * sensitivity + remainderX
                let deltaY = (translation.y - lastPanTranslation.y) * sensitivity + remainderY
                lastPanTranslation = translation

                let moveX = Int16(clamping: Int(deltaX.rounded(.towardZero)))
                let moveY = Int16(clamping: Int(deltaY.rounded(.towardZero)))
                remainderX = deltaX - CGFloat(moveX)
                remainderY = deltaY - CGFloat(moveY)

                if moveX != 0 || moveY != 0 {
                    LiSendMouseMoveEvent(moveX, moveY)
                }
            case .ended, .cancelled, .failed:
                lastPanTranslation = .zero
                remainderX = 0
                remainderY = 0
            default:
                break
            }
        }

        @objc func handleTwoFingerScroll(_ gesture: UIPanGestureRecognizer) {
            guard isEnabled else { return }
            switch gesture.state {
            case .began:
                lastScrollTranslation = .zero
            case .changed:
                let translation = gesture.translation(in: gesture.view)
                let dy = translation.y - lastScrollTranslation.y
                let dx = translation.x - lastScrollTranslation.x
                lastScrollTranslation = translation

                let vAmount = Int16(clamping: Int((dy * 3.0).rounded()))
                let hAmount = Int16(clamping: Int((dx * 3.0).rounded()))
                if vAmount != 0 {
                    LiSendHighResScrollEvent(vAmount)
                }
                if hAmount != 0 {
                    LiSendHighResHScrollEvent(hAmount)
                }
            case .ended, .cancelled, .failed:
                lastScrollTranslation = .zero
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
