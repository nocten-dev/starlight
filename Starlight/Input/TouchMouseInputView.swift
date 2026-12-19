import SwiftUI
import UIKit

struct MappedTouchPosition: Equatable {
    let x: Int16
    let y: Int16
    let referenceWidth: Int16
    let referenceHeight: Int16
}

enum TouchCoordinateMapper {
    /// Maps a point in the display view's bounds to stream coordinates accounting for `AVLayerVideoGravity`.
    static func map(
        point: CGPoint,
        in viewSize: CGSize,
        videoSize: CGSize,
        scalingMode: VideoScalingMode
    ) -> MappedTouchPosition? {
        guard viewSize.width > 1, viewSize.height > 1 else { return nil }

        guard videoSize.width > 1, videoSize.height > 1 else {
            let clampedX = max(0, min(viewSize.width, point.x))
            let clampedY = max(0, min(viewSize.height, point.y))
            return MappedTouchPosition(
                x: Int16(clamping: Int(clampedX.rounded())),
                y: Int16(clamping: Int(clampedY.rounded())),
                referenceWidth: Int16(clamping: Int(viewSize.width.rounded())),
                referenceHeight: Int16(clamping: Int(viewSize.height.rounded()))
            )
        }

        let normalizedX: CGFloat
        let normalizedY: CGFloat

        switch scalingMode {
        case .stretch:
            normalizedX = point.x / viewSize.width
            normalizedY = point.y / viewSize.height
        case .fit:
            let scale = min(viewSize.width / videoSize.width, viewSize.height / videoSize.height)
            let renderedW = videoSize.width * scale
            let renderedH = videoSize.height * scale
            let originX = (viewSize.width - renderedW) * 0.5
            let originY = (viewSize.height - renderedH) * 0.5
            normalizedX = (point.x - originX) / renderedW
            normalizedY = (point.y - originY) / renderedH
        case .fill:
            let scale = max(viewSize.width / videoSize.width, viewSize.height / videoSize.height)
            let renderedW = videoSize.width * scale
            let renderedH = videoSize.height * scale
            let originX = (viewSize.width - renderedW) * 0.5
            let originY = (viewSize.height - renderedH) * 0.5
            normalizedX = (point.x - originX) / renderedW
            normalizedY = (point.y - originY) / renderedH
        }

        let clampedNormX = max(0, min(1, normalizedX))
        let clampedNormY = max(0, min(1, normalizedY))
        let refW = max(1, Int(videoSize.width.rounded()))
        let refH = max(1, Int(videoSize.height.rounded()))
        let mappedX = Int((clampedNormX * CGFloat(refW)).rounded())
        let mappedY = Int((clampedNormY * CGFloat(refH)).rounded())

        return MappedTouchPosition(
            x: Int16(clamping: mappedX),
            y: Int16(clamping: mappedY),
            referenceWidth: Int16(clamping: refW),
            referenceHeight: Int16(clamping: refH)
        )
    }
}

struct TouchMouseInputView: UIViewRepresentable {
    var isEnabled: Bool
    var touchMode: TouchInputMode
    var scalingMode: VideoScalingMode
    var videoSize: CGSize
    var onEdgeSwipeDisconnect: () -> Void
    var onTouchActivity: () -> Void = {}

    func makeCoordinator() -> Coordinator {
        Coordinator(
            touchMode: touchMode,
            scalingMode: scalingMode,
            videoSize: videoSize,
            onEdgeSwipeDisconnect: onEdgeSwipeDisconnect,
            onTouchActivity: onTouchActivity
        )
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
        singleTap.isEnabled = (touchMode == .trackpad)
        context.coordinator.singleTapRecognizer = singleTap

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
        oneFingerPan.isEnabled = (touchMode == .trackpad)
        context.coordinator.oneFingerPanRecognizer = oneFingerPan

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
        context.coordinator.scalingMode = scalingMode
        context.coordinator.videoSize = videoSize
        context.coordinator.onEdgeSwipeDisconnect = onEdgeSwipeDisconnect
        context.coordinator.onTouchActivity = onTouchActivity
        context.coordinator.singleTapRecognizer?.isEnabled = (touchMode == .trackpad)
        context.coordinator.oneFingerPanRecognizer?.isEnabled = (touchMode == .trackpad)
    }

    final class DirectTouchSurfaceView: UIView {
        weak var coordinator: Coordinator?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesBegan(touches, with: event)
            guard let coordinator, coordinator.isEnabled else {
                return
            }
            coordinator.onTouchActivity()
            guard coordinator.touchMode == .direct else {
                return
            }
            let activeCount = event?.allTouches?.filter {
                $0.phase != .ended && $0.phase != .cancelled
            }.count ?? touches.count
            if activeCount > 1 {
                releaseDirectMouseIfNeeded()
                return
            }
            guard touches.count == 1, let touch = touches.first else {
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
        var scalingMode: VideoScalingMode
        var videoSize: CGSize
        var onEdgeSwipeDisconnect: () -> Void
        var onTouchActivity: () -> Void
        var directLeftMouseDown = false
        weak var singleTapRecognizer: UITapGestureRecognizer?
        weak var oneFingerPanRecognizer: UIPanGestureRecognizer?

        private var lastPanTranslation: CGPoint = .zero
        private var remainderX: CGFloat = 0
        private var remainderY: CGFloat = 0
        private var lastScrollTranslation: CGPoint = .zero

        init(
            touchMode: TouchInputMode,
            scalingMode: VideoScalingMode,
            videoSize: CGSize,
            onEdgeSwipeDisconnect: @escaping () -> Void,
            onTouchActivity: @escaping () -> Void
        ) {
            self.touchMode = touchMode
            self.scalingMode = scalingMode
            self.videoSize = videoSize
            self.onEdgeSwipeDisconnect = onEdgeSwipeDisconnect
            self.onTouchActivity = onTouchActivity
        }

        func sendAbsolutePosition(point: CGPoint, in size: CGSize) {
            guard let mapped = TouchCoordinateMapper.map(
                point: point,
                in: size,
                videoSize: videoSize,
                scalingMode: scalingMode
            ) else {
                return
            }
            LiSendMousePositionEvent(mapped.x, mapped.y, mapped.referenceWidth, mapped.referenceHeight)
        }

        @objc func handleLeftEdgeSwipe(_ gesture: UIScreenEdgePanGestureRecognizer) {
            guard isEnabled, gesture.state == .ended else { return }
            let translation = gesture.translation(in: gesture.view)
            if translation.x > 80 {
                onEdgeSwipeDisconnect()
            }
        }

        @objc func handleSingleTap(_ gesture: UITapGestureRecognizer) {
            // Direct mode already sends press on touchesBegan and release on touchesEnded.
            guard isEnabled, touchMode == .trackpad, gesture.state == .ended else { return }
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
