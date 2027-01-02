import AppKit
import Foundation
import StarlightCore
import SwiftUI

struct MacDisplaySafeArea: Equatable, Sendable {
    let screenFrame: CGRect
    let topInsetPoints: CGFloat
    let leftInsetPoints: CGFloat
    let bottomInsetPoints: CGFloat
    let rightInsetPoints: CGFloat
    let scale: CGFloat

    static let empty = MacDisplaySafeArea(
        screenFrame: .zero,
        topInsetPoints: 0,
        leftInsetPoints: 0,
        bottomInsetPoints: 0,
        rightInsetPoints: 0,
        scale: 1
    )

    var hasNotch: Bool { topInsetPoints > 0 }

    var hasInsets: Bool {
        topInsetPoints > 0 || leftInsetPoints > 0 || bottomInsetPoints > 0 || rightInsetPoints > 0
    }

    var nativePixelSize: CGSize {
        CGSize(width: max(0, screenFrame.width * scale), height: max(0, screenFrame.height * scale))
    }

    var safeScreenRect: CGRect {
        CGRect(
            x: screenFrame.minX + leftInsetPoints,
            y: screenFrame.minY + bottomInsetPoints,
            width: max(0, screenFrame.width - leftInsetPoints - rightInsetPoints),
            height: max(0, screenFrame.height - topInsetPoints - bottomInsetPoints)
        )
    }

    var safeAreaPixelSize: CGSize {
        CGSize(
            width: safeScreenRect.width * scale,
            height: safeScreenRect.height * scale
        )
    }

    static func from(
        screenFrame: CGRect,
        safeAreaInsets: NSEdgeInsets,
        auxiliaryTopLeftArea: CGRect?,
        auxiliaryTopRightArea: CGRect?,
        scale: CGFloat
    ) -> MacDisplaySafeArea {
        let auxHeight = max(auxiliaryTopLeftArea?.height ?? 0, auxiliaryTopRightArea?.height ?? 0)
        let top = max(max(0, safeAreaInsets.top), max(0, auxHeight))
        return MacDisplaySafeArea(
            screenFrame: screenFrame,
            topInsetPoints: top,
            leftInsetPoints: max(0, safeAreaInsets.left),
            bottomInsetPoints: max(0, safeAreaInsets.bottom),
            rightInsetPoints: max(0, safeAreaInsets.right),
            scale: max(1, scale)
        )
    }

    @MainActor
    static func from(screen: NSScreen) -> MacDisplaySafeArea {
        from(
            screenFrame: screen.frame,
            safeAreaInsets: screen.safeAreaInsets,
            auxiliaryTopLeftArea: screen.auxiliaryTopLeftArea,
            auxiliaryTopRightArea: screen.auxiliaryTopRightArea,
            scale: screen.backingScaleFactor
        )
    }

    func windowSafeAreaInsets(
        windowContentSize: CGSize,
        windowFrameInScreen: CGRect?,
        isFullScreen: Bool
    ) -> NSEdgeInsets {
        guard hasInsets else { return NSEdgeInsets() }
        if let frame = windowFrameInScreen, frame.width > 0, frame.height > 0 {
            // AppKit screen coordinates use a bottom-left origin (+Y up).
            let top = min(topInsetPoints, max(0, frame.maxY - safeScreenRect.maxY))
            let bottom = min(bottomInsetPoints, max(0, safeScreenRect.minY - frame.minY))
            let left = min(leftInsetPoints, max(0, safeScreenRect.minX - frame.minX))
            let right = min(rightInsetPoints, max(0, frame.maxX - safeScreenRect.maxX))
            return NSEdgeInsets(top: top, left: left, bottom: bottom, right: right)
        }
        guard isFullScreen, screenFrame.width > 0, screenFrame.height > 0 else {
            return NSEdgeInsets()
        }
        let extraHeight = max(0, windowContentSize.height - safeScreenRect.height)
        let extraWidth = max(0, windowContentSize.width - safeScreenRect.width)
        let top = min(topInsetPoints, extraHeight)
        let bottom = min(bottomInsetPoints, max(0, extraHeight - top))
        let left = min(leftInsetPoints, extraWidth)
        let right = min(rightInsetPoints, max(0, extraWidth - left))
        return NSEdgeInsets(top: top, left: left, bottom: bottom, right: right)
    }

    func sceneMetrics(
        windowContentSize: CGSize,
        windowFrameInScreen: CGRect?,
        isFullScreen: Bool,
        scale fallbackScale: CGFloat
    ) -> StreamSceneMetrics {
        let activeScale = screenFrame.width > 0 ? scale : max(1, fallbackScale)
        let baseSize: CGSize
        if let frame = windowFrameInScreen, frame.width > 0, frame.height > 0 {
            baseSize = frame.size
        } else {
            baseSize = windowContentSize
        }
        let insets = windowSafeAreaInsets(
            windowContentSize: baseSize,
            windowFrameInScreen: windowFrameInScreen,
            isFullScreen: isFullScreen
        )
        return StreamSceneMetrics(
            nativePixels: CGSize(width: baseSize.width * activeScale, height: baseSize.height * activeScale),
            leadingInsetPixels: insets.left * activeScale,
            trailingInsetPixels: insets.right * activeScale,
            topInsetPixels: insets.top * activeScale,
            bottomInsetPixels: insets.bottom * activeScale,
            scale: activeScale
        )
    }
}

enum MacStreamSafeAreaLayout {
    static func topInset(
        shape: VideoShape,
        isFullScreen: Bool,
        windowSafeAreaInsets: NSEdgeInsets,
        titleBarHeight: CGFloat = 0
    ) -> CGFloat {
        guard isFullScreen else { return max(0, titleBarHeight) }
        guard shape == .fit else { return 0 }
        return max(0, windowSafeAreaInsets.top)
    }
}

extension CGRect {
    /// AppKit screen coordinates put the title bar at maxY, so trimming the height removes it.
    func belowTitleBar(_ height: CGFloat) -> CGRect {
        CGRect(x: minX, y: minY, width: width, height: max(0, self.height - max(0, height)))
    }
}

extension NSWindow {
    var starlightContentFrameInScreen: CGRect? {
        guard let contentView else { return nil }
        let inWindow = contentView.convert(contentView.bounds, to: nil)
        return convertToScreen(inWindow)
    }

    func resizeStreamContent(to targetSize: CGSize, centerOnScreen: Bool) {
        guard !styleMask.contains(.fullScreen),
              targetSize.width > 0,
              targetSize.height > 0 else {
            return
        }
        setContentSize(targetSize)
        if centerOnScreen, let visible = (screen ?? NSScreen.main)?.visibleFrame {
            let clampedX = max(visible.minX, min(visible.midX - frame.width / 2, visible.maxX - frame.width))
            let clampedY = max(visible.minY, min(visible.midY - frame.height / 2, visible.maxY - frame.height))
            setFrameOrigin(CGPoint(x: clampedX.rounded(), y: clampedY.rounded()))
        }
    }
}

struct MacDisplayCapabilities: Equatable, Sendable {
    let maxFPS: Int
    let supportsHDR: Bool
    let safeArea: MacDisplaySafeArea
    let isFullScreen: Bool
    let windowContentFrameInScreen: CGRect?

    static let `default` = MacDisplayCapabilities(
        maxFPS: 60,
        supportsHDR: false,
        safeArea: .empty,
        isFullScreen: false,
        windowContentFrameInScreen: nil
    )

    static func from(
        edrHeadroom: CGFloat,
        maxFPS: Int,
        safeArea: MacDisplaySafeArea = .empty,
        isFullScreen: Bool = false,
        windowContentFrameInScreen: CGRect? = nil
    ) -> MacDisplayCapabilities {
        MacDisplayCapabilities(
            maxFPS: max(60, maxFPS),
            supportsHDR: edrHeadroom > 1.0,
            safeArea: safeArea,
            isFullScreen: isFullScreen,
            windowContentFrameInScreen: windowContentFrameInScreen
        )
    }

    @MainActor
    static func from(screen: NSScreen, window: NSWindow? = nil) -> MacDisplayCapabilities {
        from(
            edrHeadroom: screen.maximumPotentialExtendedDynamicRangeColorComponentValue,
            maxFPS: screen.maximumFramesPerSecond,
            safeArea: MacDisplaySafeArea.from(screen: screen),
            isFullScreen: window?.styleMask.contains(.fullScreen) ?? false,
            windowContentFrameInScreen: window?.starlightContentFrameInScreen
        )
    }
}

@MainActor
final class MacStreamActivityGuard {
    nonisolated(unsafe) private var token: NSObjectProtocol?

    var isActive: Bool { token != nil }

    func begin(reason: String = "Game streaming") {
        guard token == nil else { return }
        token = ProcessInfo.processInfo.beginActivity(
            options: [.idleDisplaySleepDisabled, .userInitiated],
            reason: reason
        )
    }

    func end() {
        guard let active = token else { return }
        ProcessInfo.processInfo.endActivity(active)
        token = nil
    }

    deinit {
        if let active = token {
            ProcessInfo.processInfo.endActivity(active)
        }
    }
}

struct MacDisplayCapabilitiesObserver: NSViewRepresentable {
    let onUpdate: (MacDisplayCapabilities) -> Void

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onUpdate = onUpdate
        return view
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        nsView.onUpdate = onUpdate
        nsView.reportCapabilities()
    }

    final class ObserverView: NSView {
        var onUpdate: ((MacDisplayCapabilities) -> Void)?
        nonisolated(unsafe) private var tokens: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            installObservers()
            reportCapabilities()
        }

        deinit {
            for token in tokens {
                NotificationCenter.default.removeObserver(token)
            }
        }

        private func installObservers() {
            let center = NotificationCenter.default
            for token in tokens {
                center.removeObserver(token)
            }
            tokens.removeAll()

            let screenParams = center.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reportCapabilities()
                }
            }
            tokens.append(screenParams)

            guard let window else { return }
            let windowNotifications: [Notification.Name] = [
                NSWindow.didChangeScreenNotification,
                NSWindow.didChangeScreenProfileNotification,
                NSWindow.didResizeNotification,
                NSWindow.didMoveNotification,
                NSWindow.didEnterFullScreenNotification,
                NSWindow.didExitFullScreenNotification
            ]
            for name in windowNotifications {
                let token = center.addObserver(
                    forName: name,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.reportCapabilities()
                    }
                }
                tokens.append(token)
            }
        }

        func reportCapabilities() {
            guard let screen = window?.screen ?? NSScreen.main else { return }
            onUpdate?(MacDisplayCapabilities.from(screen: screen, window: window))
        }
    }
}

struct MacWindowLookupView: NSViewRepresentable {
    let onWindowReady: (NSWindow) -> Void

    func makeNSView(context: Context) -> LookupView {
        let view = LookupView()
        view.onWindowReady = onWindowReady
        return view
    }

    func updateNSView(_ nsView: LookupView, context: Context) {
        nsView.onWindowReady = onWindowReady
        nsView.reportIfNeeded()
    }

    final class LookupView: NSView {
        var onWindowReady: ((NSWindow) -> Void)?
        private weak var reportedWindow: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            reportIfNeeded()
        }

        func reportIfNeeded() {
            guard let window, reportedWindow !== window else { return }
            reportedWindow = window
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                self.onWindowReady?(window)
            }
        }
    }
}

struct MacStreamWindowAdapter: NSViewRepresentable {
    let onWindowReady: (NSWindow) -> Void
    let onFullScreenChanged: (Bool) -> Void
    var onWindowWillClose: (() -> Void)? = nil

    func makeNSView(context: Context) -> AdapterView {
        let view = AdapterView()
        view.onWindowReady = onWindowReady
        view.onFullScreenChanged = onFullScreenChanged
        view.onWindowWillClose = onWindowWillClose
        return view
    }

    func updateNSView(_ nsView: AdapterView, context: Context) {
        nsView.onWindowReady = onWindowReady
        nsView.onFullScreenChanged = onFullScreenChanged
        nsView.onWindowWillClose = onWindowWillClose
        nsView.attachIfNeeded()
    }

    static func dismantleNSView(_ nsView: AdapterView, coordinator: ()) {
        nsView.restoreWindow()
    }

    final class AdapterView: NSView {
        var onWindowReady: ((NSWindow) -> Void)?
        var onFullScreenChanged: ((Bool) -> Void)?
        var onWindowWillClose: (() -> Void)?

        private weak var configuredWindow: NSWindow?
        private var savedTitleVisibility: NSWindow.TitleVisibility?
        private var savedTitlebarTransparent: Bool?
        nonisolated(unsafe) private var tokens: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attachIfNeeded()
        }

        deinit {
            for token in tokens {
                NotificationCenter.default.removeObserver(token)
            }
        }

        func attachIfNeeded() {
            guard let window else { return }
            if configuredWindow === window {
                onWindowReady?(window)
                return
            }
            restoreWindow()
            configuredWindow = window
            savedTitleVisibility = window.titleVisibility
            savedTitlebarTransparent = window.titlebarAppearsTransparent

            window.collectionBehavior.insert(.fullScreenPrimary)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true

            let center = NotificationCenter.default
            let enterToken = center.addObserver(
                forName: NSWindow.didEnterFullScreenNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onFullScreenChanged?(true)
                }
            }
            let exitToken = center.addObserver(
                forName: NSWindow.didExitFullScreenNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onFullScreenChanged?(false)
                }
            }
            let closeToken = center.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onWindowWillClose?()
                }
            }
            tokens = [enterToken, exitToken, closeToken]

            onFullScreenChanged?(window.styleMask.contains(.fullScreen))
            onWindowReady?(window)
        }

        func restoreWindow() {
            let center = NotificationCenter.default
            for token in tokens {
                center.removeObserver(token)
            }
            tokens.removeAll()

            if let window = configuredWindow {
                if let savedTitleVisibility {
                    window.titleVisibility = savedTitleVisibility
                }
                if let savedTitlebarTransparent {
                    window.titlebarAppearsTransparent = savedTitlebarTransparent
                }
            }
            configuredWindow = nil
            savedTitleVisibility = nil
            savedTitlebarTransparent = nil
        }
    }
}
