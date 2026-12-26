import SwiftUI
import UIKit

struct MappedTouchPosition: Equatable {
    let x: Int16
    let y: Int16
    let referenceWidth: Int16
    let referenceHeight: Int16
}

enum TouchCoordinateMapper {
    /// Where the picture is drawn in the view: the letterbox and pillarbox bars are outside it, a fill crop reaches past the view.
    static func drawnVideoRect(in viewSize: CGSize, videoSize: CGSize, scalingMode: VideoScalingMode) -> CGRect {
        let whole = CGRect(origin: .zero, size: viewSize)
        guard videoSize.width > 1, videoSize.height > 1 else { return whole }
        let scale: CGFloat
        switch scalingMode {
        case .stretch: return whole
        case .fit: scale = min(viewSize.width / videoSize.width, viewSize.height / videoSize.height)
        case .fill: scale = max(viewSize.width / videoSize.width, viewSize.height / videoSize.height)
        }
        let size = CGSize(width: videoSize.width * scale, height: videoSize.height * scale)
        return CGRect(
            x: (viewSize.width - size.width) * 0.5,
            y: (viewSize.height - size.height) * 0.5,
            width: size.width,
            height: size.height
        )
    }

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

        let drawn = drawnVideoRect(in: viewSize, videoSize: videoSize, scalingMode: scalingMode)
        let clampedNormX = max(0, min(1, (point.x - drawn.minX) / drawn.width))
        let clampedNormY = max(0, min(1, (point.y - drawn.minY) / drawn.height))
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
    /// true only for the surface that sits exactly over the picture
    var tracksPointer = false
    var onEdgeSwipeDisconnect: () -> Void
    var onTouchActivity: () -> Void = {}

    func makeCoordinator() -> Coordinator {
        Coordinator(
            touchMode: touchMode,
            scalingMode: scalingMode,
            videoSize: videoSize,
            tracksPointer: tracksPointer,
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

        // a pencil that draws as a pen must not also pan, tap, scroll or pull the edge swipe
        for recognizer in [edgeSwipe, singleTap, twoFingerTap, oneFingerPan, twoFingerScroll] as [UIGestureRecognizer] {
            recognizer.delegate = context.coordinator
        }

        oneFingerPan.require(toFail: edgeSwipe)
        singleTap.require(toFail: twoFingerTap)
        singleTap.require(toFail: oneFingerPan)
        singleTap.require(toFail: edgeSwipe)

        let hover = UIHoverGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleHover(_:))
        )

        view.addGestureRecognizer(hover)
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
        context.coordinator.tracksPointer = tracksPointer
        context.coordinator.onEdgeSwipeDisconnect = onEdgeSwipeDisconnect
        context.coordinator.onTouchActivity = onTouchActivity
        if !isEnabled { context.coordinator.cancelPencil() }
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
            let (pencils, touches) = coordinator.split(touches)
            if let pencil = pencils.first {
                coordinator.pencilBegan(pencil, in: self)
            }
            guard !touches.isEmpty else { return }
            // a mouse or trackpad click reaches the host through the mouse handlers, never as a finger
            if let pointer = touches.first(where: { $0.type == .indirectPointer }) {
                coordinator.sendPointerPosition(point: pointer.location(in: self), in: bounds.size)
                return
            }
            guard coordinator.touchMode == .direct else {
                return
            }
            let activeCount = event?.allTouches?.filter {
                $0.type != .indirectPointer && !coordinator.isPenTouch($0) && $0.phase != .ended && $0.phase != .cancelled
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
            guard let coordinator, coordinator.isEnabled else { return }
            let (pencils, touches) = coordinator.split(touches)
            if let pencil = pencils.first {
                coordinator.pencilMoved(pencil, with: event, in: self)
            }
            guard !touches.isEmpty else { return }
            // hover stops while a button is down, so a drag with the mouse reports its position here
            if let pointer = touches.first(where: { $0.type == .indirectPointer }) {
                coordinator.sendPointerPosition(point: pointer.location(in: self), in: bounds.size)
                return
            }
            guard coordinator.touchMode == .direct, coordinator.directLeftMouseDown, let touch = touches.first else {
                return
            }
            coordinator.sendAbsolutePosition(point: touch.location(in: self), in: bounds.size)
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesEnded(touches, with: event)
            finish(touches, cancelled: false)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesCancelled(touches, with: event)
            finish(touches, cancelled: true)
        }

        private func finish(_ touches: Set<UITouch>, cancelled: Bool) {
            guard let coordinator else {
                releaseDirectMouseIfNeeded()
                return
            }
            let (pencils, others) = coordinator.split(touches)
            if let pencil = pencils.first {
                coordinator.pencilEnded(pencil, cancelled: cancelled, in: self)
            }
            if pencils.isEmpty || !others.isEmpty {
                releaseDirectMouseIfNeeded()
            }
        }

        private func releaseDirectMouseIfNeeded() {
            guard let coordinator, coordinator.directLeftMouseDown else { return }
            coordinator.directLeftMouseDown = false
            LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), BUTTON_LEFT)
        }
    }

    static func dismantleUIView(_ uiView: DirectTouchSurfaceView, coordinator: Coordinator) {
        coordinator.cancelPencil()
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isEnabled = true
        var touchMode: TouchInputMode
        var scalingMode: VideoScalingMode
        var videoSize: CGSize
        var tracksPointer: Bool
        var onEdgeSwipeDisconnect: () -> Void
        var onTouchActivity: () -> Void
        var directLeftMouseDown = false
        var pointerState: StreamPointerState = .shared
        weak var singleTapRecognizer: UITapGestureRecognizer?
        weak var oneFingerPanRecognizer: UIPanGestureRecognizer?

        private var activePencil: UITouch?
        private var lastPencilSample: PencilSample?
        private var pencilHovering = false
        private var lastPanTranslation: CGPoint = .zero
        private var remainderX: CGFloat = 0
        private var remainderY: CGFloat = 0
        private var lastScrollTranslation: CGPoint = .zero

        init(
            touchMode: TouchInputMode,
            scalingMode: VideoScalingMode,
            videoSize: CGSize,
            tracksPointer: Bool,
            onEdgeSwipeDisconnect: @escaping () -> Void,
            onTouchActivity: @escaping () -> Void
        ) {
            self.touchMode = touchMode
            self.scalingMode = scalingMode
            self.videoSize = videoSize
            self.tracksPointer = tracksPointer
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

        /// The ipad's own pointer over the picture, when the lock is not in effect. Moves go to the host only while input is captured.
        func sendPointerPosition(point: CGPoint, in size: CGSize) {
            guard isEnabled, tracksPointer, let mapped = StreamPointerPolicy.position(
                of: point,
                in: size,
                videoSize: videoSize,
                scalingMode: scalingMode,
                mode: pointerState.mode
            ) else { return }
            LiSendMousePositionEvent(mapped.x, mapped.y, mapped.referenceWidth, mapped.referenceHeight)
        }

        @objc func handleHover(_ gesture: UIHoverGestureRecognizer) {
            guard let view = gesture.view else { return }
            if handlePencilHover(gesture, in: view) { return }
            guard gesture.state == .began || gesture.state == .changed else { return }
            sendPointerPosition(point: gesture.location(in: view), in: view.bounds.size)
        }

        // MARK: pencil

        private var pencilRoute: PencilRoute {
            guard tracksPointer else { return .finger }
            return PencilPolicy.route(featureFlags: LiGetHostFeatureFlags(), pointerMode: pointerState.mode)
        }

        /// A touch the pen path owns, so the finger paths and the gesture recognizers leave it alone.
        func isPenTouch(_ touch: UITouch) -> Bool {
            guard touch.type == .pencil else { return false }
            return touch === activePencil || pencilRoute != .finger
        }

        func split(_ touches: Set<UITouch>) -> (pencils: [UITouch], others: Set<UITouch>) {
            let pencils = touches.filter { isPenTouch($0) }
            return (Array(pencils), touches.subtracting(pencils))
        }

        func pencilBegan(_ touch: UITouch, in view: UIView) {
            guard pencilRoute == .pen,
                  let sample = contactSample(touch, phase: .began, in: view) else { return }
            activePencil = touch
            pencilHovering = false
            send(sample)
        }

        func pencilMoved(_ touch: UITouch, with event: UIEvent?, in view: UIView) {
            guard touch === activePencil else { return }
            guard pencilRoute == .pen else {
                cancelPencil()
                return
            }
            // every sample since the last frame, so a fast stroke stays smooth
            for sample in event?.coalescedTouches(for: touch) ?? [touch] {
                if let mapped = contactSample(sample, phase: .moved, in: view) {
                    send(mapped)
                }
            }
        }

        func pencilEnded(_ touch: UITouch, cancelled: Bool, in view: UIView) {
            guard touch === activePencil else { return }
            activePencil = nil
            guard let sample = contactSample(touch, phase: cancelled ? .cancelled : .ended, in: view) else { return }
            send(sample)
        }

        /// the stream stopped or input was released with the tip down or hovering: the host must not keep a stroke open
        func cancelPencil() {
            if activePencil != nil, let last = lastPencilSample {
                activePencil = nil
                send(last.with(eventType: PencilEventMapper.cancel))
            } else if pencilHovering, let last = lastPencilSample {
                send(last.with(eventType: PencilEventMapper.hoverLeave))
            }
            activePencil = nil
            pencilHovering = false
        }

        private func handlePencilHover(_ gesture: UIHoverGestureRecognizer, in view: UIView) -> Bool {
            let route = pencilRoute
            guard route != .finger, pencilHovering || PencilPolicy.isPencilHover(zOffset: gesture.zOffset) else {
                return false
            }
            switch gesture.state {
            case .began, .changed:
                if route == .dropped {
                    cancelPencil()
                    return true
                }
                // the tip is down: the contact events carry the position
                guard activePencil == nil else { return true }
                guard let sample = PencilEventMapper.hoverSample(
                    point: gesture.location(in: view),
                    in: view.bounds.size,
                    videoSize: videoSize,
                    scalingMode: scalingMode,
                    zOffset: gesture.zOffset,
                    altitudeAngle: gesture.altitudeAngle,
                    azimuthAngle: gesture.azimuthAngle(in: view)
                ) else { return true }
                pencilHovering = true
                send(sample)
            case .ended, .cancelled, .failed:
                if pencilHovering, let last = lastPencilSample {
                    pencilHovering = false
                    send(last.with(eventType: PencilEventMapper.hoverLeave))
                }
            default:
                break
            }
            return true
        }

        private func contactSample(_ touch: UITouch, phase: UITouch.Phase, in view: UIView) -> PencilSample? {
            PencilEventMapper.contactSample(
                phase: phase,
                point: touch.location(in: view),
                in: view.bounds.size,
                videoSize: videoSize,
                scalingMode: scalingMode,
                force: touch.force,
                maximumPossibleForce: touch.maximumPossibleForce,
                altitudeAngle: touch.altitudeAngle,
                azimuthAngle: touch.azimuthAngle(in: view)
            )
        }

        private func send(_ sample: PencilSample) {
            lastPencilSample = sample
            PencilSender.send(sample)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            !isPenTouch(touch)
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
