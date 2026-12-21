import AppKit
import Foundation
import SwiftUI

struct MacDisplayCapabilities: Equatable, Sendable {
    let maxFPS: Int
    let supportsHDR: Bool

    static func from(edrHeadroom: CGFloat, maxFPS: Int) -> MacDisplayCapabilities {
        MacDisplayCapabilities(
            maxFPS: max(60, maxFPS),
            supportsHDR: edrHeadroom > 1.0
        )
    }

    @MainActor
    static func from(screen: NSScreen) -> MacDisplayCapabilities {
        from(
            edrHeadroom: screen.maximumPotentialExtendedDynamicRangeColorComponentValue,
            maxFPS: screen.maximumFramesPerSecond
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
            let changedScreen = center.addObserver(
                forName: NSWindow.didChangeScreenNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reportCapabilities()
                }
            }
            let changedProfile = center.addObserver(
                forName: NSWindow.didChangeScreenProfileNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reportCapabilities()
                }
            }
            tokens.append(contentsOf: [changedScreen, changedProfile])
        }

        func reportCapabilities() {
            guard let screen = window?.screen ?? NSScreen.main else { return }
            onUpdate?(MacDisplayCapabilities.from(screen: screen))
        }
    }
}

struct MacStreamWindowAdapter: NSViewRepresentable {
    let onWindowReady: (NSWindow) -> Void
    let onFullScreenChanged: (Bool) -> Void

    func makeNSView(context: Context) -> AdapterView {
        let view = AdapterView()
        view.onWindowReady = onWindowReady
        view.onFullScreenChanged = onFullScreenChanged
        return view
    }

    func updateNSView(_ nsView: AdapterView, context: Context) {
        nsView.onWindowReady = onWindowReady
        nsView.onFullScreenChanged = onFullScreenChanged
        nsView.attachIfNeeded()
    }

    static func dismantleNSView(_ nsView: AdapterView, coordinator: ()) {
        nsView.restoreWindow()
    }

    final class AdapterView: NSView {
        var onWindowReady: ((NSWindow) -> Void)?
        var onFullScreenChanged: ((Bool) -> Void)?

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
            tokens = [enterToken, exitToken]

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
