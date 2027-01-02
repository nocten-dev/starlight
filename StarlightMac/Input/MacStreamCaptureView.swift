import AppKit
import CoreGraphics
import StarlightCore
import SwiftUI

struct MacStreamCaptureView: NSViewRepresentable {
    let controller: MacInputCaptureController
    let videoSize: CGSize
    var scalingMode: VideoScalingMode = .fit
    var onShortcut: (MacStreamShortcut) -> Void = { _ in }
    var onGrab: () -> Void = {}

    func makeNSView(context: Context) -> MacInputCaptureHostView {
        let view = MacInputCaptureHostView(frame: .zero)
        view.controller = controller
        view.videoSize = videoSize
        view.scalingMode = scalingMode
        view.onShortcut = onShortcut
        view.onGrab = onGrab
        return view
    }

    func updateNSView(_ nsView: MacInputCaptureHostView, context: Context) {
        nsView.controller = controller
        nsView.videoSize = videoSize
        nsView.scalingMode = scalingMode
        nsView.onShortcut = onShortcut
        nsView.onGrab = onGrab
    }

    static func dismantleNSView(_ nsView: MacInputCaptureHostView, coordinator: ()) {
        nsView.tearDown()
    }
}

final class MacInputCaptureHostView: NSView {
    var controller: MacInputCaptureController?
    var videoSize: CGSize = .zero
    var scalingMode: VideoScalingMode = .fit
    var onShortcut: (MacStreamShortcut) -> Void = { _ in }
    var onGrab: () -> Void = {}

    private var pointerTrackingArea: NSTrackingArea?
    nonisolated(unsafe) private var eventMonitor: Any?
    nonisolated(unsafe) private var notificationTokens: [NSObjectProtocol] = []

    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = pointerTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        pointerTrackingArea = area
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            installMonitors()
        } else {
            tearDown()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        if !forwardAbsoluteMove(event) {
            super.mouseMoved(with: event)
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        guard let window, controller?.confinesPointer == true else { return }
        let area = window.convertToScreen(convert(bounds, to: nil)).insetBy(dx: 2, dy: 2)
        let pointer = NSEvent.mouseLocation
        // CoreGraphics counts down from the top of the main display, AppKit up from the bottom.
        CGWarpMouseCursorPosition(CGPoint(
            x: min(max(pointer.x, area.minX), area.maxX),
            y: CGDisplayBounds(CGMainDisplayID()).height - min(max(pointer.y, area.minY), area.maxY)
        ))
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    // The click that brings the window forward also grabs the mouse.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if let controller, controller.isStreamActive, !controller.isCaptured,
           MacPointerPolicy.isOverPicture(
               convert(event.locationInWindow, from: nil),
               in: bounds.size,
               videoSize: videoSize,
               scalingMode: scalingMode,
               isFlipped: isFlipped
           ) {
            onGrab()
            return
        }
        if !forwardAbsoluteButton(buttonNumber: 0, pressed: true, event: event) {
            super.mouseDown(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if !forwardAbsoluteMove(event) {
            super.mouseDragged(with: event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if !forwardAbsoluteButton(buttonNumber: 0, pressed: false, event: event) {
            super.mouseUp(with: event)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if !forwardAbsoluteButton(buttonNumber: 1, pressed: true, event: event) {
            super.rightMouseDown(with: event)
        }
    }

    override func rightMouseDragged(with event: NSEvent) {
        if !forwardAbsoluteMove(event) {
            super.rightMouseDragged(with: event)
        }
    }

    override func rightMouseUp(with event: NSEvent) {
        if !forwardAbsoluteButton(buttonNumber: 1, pressed: false, event: event) {
            super.rightMouseUp(with: event)
        }
    }

    override func otherMouseDown(with event: NSEvent) {
        if !forwardAbsoluteButton(buttonNumber: event.buttonNumber, pressed: true, event: event) {
            super.otherMouseDown(with: event)
        }
    }

    override func otherMouseDragged(with event: NSEvent) {
        if !forwardAbsoluteMove(event) {
            super.otherMouseDragged(with: event)
        }
    }

    override func otherMouseUp(with event: NSEvent) {
        if !forwardAbsoluteButton(buttonNumber: event.buttonNumber, pressed: false, event: event) {
            super.otherMouseUp(with: event)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard let controller else {
            super.scrollWheel(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        let handled = controller.handleAbsoluteScroll(
            deltaX: event.scrollingDeltaX,
            deltaY: event.scrollingDeltaY,
            precise: event.hasPreciseScrollingDeltas,
            at: point,
            in: bounds.size,
            videoSize: videoSize,
            scalingMode: scalingMode,
            isWindowKey: window?.isKeyWindow ?? false,
            isFlipped: isFlipped
        )
        if !handled {
            super.scrollWheel(with: event)
        }
    }

    private func forwardAbsoluteMove(_ event: NSEvent) -> Bool {
        guard let controller else { return false }
        let point = convert(event.locationInWindow, from: nil)
        return controller.handleAbsoluteMouseMoved(
            point: point,
            in: bounds.size,
            videoSize: videoSize,
            scalingMode: scalingMode,
            isWindowKey: window?.isKeyWindow ?? false,
            isFlipped: isFlipped
        )
    }

    private func forwardAbsoluteButton(buttonNumber: Int, pressed: Bool, event: NSEvent) -> Bool {
        guard let controller else { return false }
        let point = convert(event.locationInWindow, from: nil)
        return controller.handleAbsoluteMouseButton(
            buttonNumber: buttonNumber,
            pressed: pressed,
            at: point,
            in: bounds.size,
            videoSize: videoSize,
            scalingMode: scalingMode,
            isWindowKey: window?.isKeyWindow ?? false,
            isFlipped: isFlipped
        )
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let controller, controller.handlePerformKeyEquivalent(modifierFlags: event.modifierFlags) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    deinit {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
        for token in notificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
    }

    func tearDown() {
        controller?.releaseCapture()
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        let center = NotificationCenter.default
        for token in notificationTokens {
            center.removeObserver(token)
        }
        notificationTokens.removeAll()
    }

    private func installMonitors() {
        tearDown()

        let mask: NSEvent.EventTypeMask = [
            .keyDown, .keyUp, .flagsChanged,
            .mouseMoved,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .leftMouseUp,
            .rightMouseDown, .rightMouseUp,
            .otherMouseDown, .otherMouseUp,
            .scrollWheel
        ]

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self,
                  let window = self.window,
                  window.isKeyWindow,
                  let controller = self.controller else {
                return event
            }
            if event.type == .keyDown, controller.isStreamActive,
               let shortcut = MacStreamShortcut.match(
                   keyCode: event.keyCode,
                   characters: event.charactersIgnoringModifiers,
                   modifierFlags: event.modifierFlags
               ) {
                if !event.isARepeat {
                    controller.prepareForShortcut()
                    self.onShortcut(shortcut)
                }
                return nil
            }
            guard controller.isCaptured else { return event }
            return self.dispatch(event, to: controller) ? nil : event
        }

        let center = NotificationCenter.default
        let appResign = center.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.controller?.handleAppResignedActive()
            }
        }
        notificationTokens.append(appResign)

        if let window {
            let winResign = center.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.controller?.handleWindowResignedKey()
                }
            }
            notificationTokens.append(winResign)
        }
    }

    private func dispatch(_ event: NSEvent, to controller: MacInputCaptureController) -> Bool {
        switch event.type {
        case .keyDown:
            return controller.handleKeyDown(
                keyCode: event.keyCode,
                modifierFlags: event.modifierFlags,
                isRepeat: event.isARepeat
            )
        case .keyUp:
            return controller.handleKeyUp(
                keyCode: event.keyCode,
                modifierFlags: event.modifierFlags
            )
        case .flagsChanged:
            return controller.handleFlagsChanged(
                keyCode: event.keyCode,
                modifierFlags: event.modifierFlags
            )
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            return controller.handleMouseMoved(deltaX: event.deltaX, deltaY: event.deltaY)
        case .leftMouseDown:
            return controller.handleMouseButton(buttonNumber: 0, pressed: true)
        case .leftMouseUp:
            return controller.handleMouseButton(buttonNumber: 0, pressed: false)
        case .rightMouseDown:
            return controller.handleMouseButton(buttonNumber: 1, pressed: true)
        case .rightMouseUp:
            return controller.handleMouseButton(buttonNumber: 1, pressed: false)
        case .otherMouseDown:
            return controller.handleMouseButton(buttonNumber: event.buttonNumber, pressed: true)
        case .otherMouseUp:
            return controller.handleMouseButton(buttonNumber: event.buttonNumber, pressed: false)
        case .scrollWheel:
            return controller.handleScroll(
                deltaX: event.scrollingDeltaX,
                deltaY: event.scrollingDeltaY,
                precise: event.hasPreciseScrollingDeltas
            )
        default:
            return false
        }
    }
}
