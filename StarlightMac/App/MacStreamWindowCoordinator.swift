import AppKit
import Observation
import StarlightCore
import SwiftUI

@MainActor
@Observable
final class MacStreamWindowCoordinator {
    private(set) var presentation: MacStreamPresentation?
    private(set) var activeStreamID: UUID?
    private(set) var isSwitchingStream = false
    private(set) var isTerminating = false

    @ObservationIgnored weak var streamWindow: NSWindow?
    @ObservationIgnored private var registeredStreamID: UUID?
    @ObservationIgnored private var prepareForTerminationHandler: (() -> Void)?
    @ObservationIgnored private var disconnectAndWaitHandler: (() async -> Void)?
    @ObservationIgnored private var quitAndDisconnectHandler: (() async -> StreamError?)?

    var hasActiveSession: Bool {
        registeredStreamID != nil && disconnectAndWaitHandler != nil
    }

    func showsStreamInMainWindow(hasActiveStream: Bool) -> Bool {
        MacStreamWindowPolicy.showsStreamInMainWindow(
            hasActiveStream: hasActiveStream,
            presentation: presentation
        )
    }

    func showsLibraryInMainWindow(hasActiveStream: Bool) -> Bool {
        MacStreamWindowPolicy.showsLibraryInMainWindow(
            hasActiveStream: hasActiveStream,
            presentation: presentation
        )
    }

    func registerSession(
        streamID: UUID,
        onPrepareForTermination: @escaping () -> Void,
        onDisconnectAndWait: @escaping () async -> Void,
        onQuitAndDisconnect: @escaping () async -> StreamError?
    ) {
        registeredStreamID = streamID
        prepareForTerminationHandler = onPrepareForTermination
        disconnectAndWaitHandler = onDisconnectAndWait
        quitAndDisconnectHandler = onQuitAndDisconnect
    }

    func unregisterSession(streamID: UUID) {
        guard registeredStreamID == streamID else { return }
        registeredStreamID = nil
        prepareForTerminationHandler = nil
        disconnectAndWaitHandler = nil
        quitAndDisconnectHandler = nil
    }

    func beginStream(
        _ context: ActiveStreamContext,
        openInNewWindow: Bool,
        openStreamWindow: () -> Void,
        dismissStreamWindow: () -> Void
    ) {
        let target = MacStreamWindowPolicy.presentation(openInNewWindow: openInNewWindow)
        let wasSeparate = (presentation == .separateWindow)
        presentation = target
        activeStreamID = context.id
        switch target {
        case .separateWindow:
            openStreamWindow()
        case .mainWindow:
            if wasSeparate {
                dismissStreamWindow()
            }
        }
    }

    func syncExternalStream(
        _ context: ActiveStreamContext?,
        openInNewWindow: Bool,
        openStreamWindow: () -> Void,
        dismissStreamWindow: () -> Void
    ) {
        guard let context else {
            if !isSwitchingStream {
                let wasSeparate = (presentation == .separateWindow)
                presentation = nil
                activeStreamID = nil
                if wasSeparate {
                    dismissStreamWindow()
                }
            }
            return
        }
        guard activeStreamID != context.id else { return }
        beginStream(
            context,
            openInNewWindow: openInNewWindow,
            openStreamWindow: openStreamWindow,
            dismissStreamWindow: dismissStreamWindow
        )
    }

    func clearStream(ifMatches streamID: UUID) {
        unregisterSession(streamID: streamID)
        guard activeStreamID == streamID else { return }
        activeStreamID = nil
        if !isSwitchingStream {
            presentation = nil
        }
    }

    func focusStreamWindow(openStreamWindow: () -> Void) {
        if let window = streamWindow, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else if presentation == .separateWindow {
            openStreamWindow()
        }
    }

    func endActiveStreamForReplacement(
        quitApp: Bool,
        model: AppModel
    ) async {
        isSwitchingStream = true
        let activeID = activeStreamID
        let activeHostID = model.activeStream?.host.id
        if quitApp, let quitHandler = quitAndDisconnectHandler {
            let err = await quitHandler()
            if let err {
                model.bannerError = err
            }
            if let activeHostID {
                await model.refreshHost(activeHostID)
            }
        } else if let disconnectHandler = disconnectAndWaitHandler {
            await disconnectHandler()
            if let activeHostID, !model.demoMode {
                await model.refreshHost(activeHostID)
            }
        }
        if let activeID {
            unregisterSession(streamID: activeID)
        }
        if model.activeStream?.id == activeID {
            model.activeStream = nil
        }
        activeStreamID = nil
    }

    func finishReplacement(
        startedNewStream: Bool,
        dismissStreamWindow: () -> Void
    ) {
        isSwitchingStream = false
        if !startedNewStream {
            let wasSeparate = (presentation == .separateWindow)
            presentation = nil
            activeStreamID = nil
            if wasSeparate {
                dismissStreamWindow()
            }
        }
    }

    func prepareForTermination() {
        isTerminating = true
        prepareForTerminationHandler?()
    }

    func disconnectForTermination(timeout: Duration = .seconds(2)) async {
        guard let handler = disconnectAndWaitHandler else { return }
        registeredStreamID = nil
        prepareForTerminationHandler = nil
        disconnectAndWaitHandler = nil
        quitAndDisconnectHandler = nil

        // Bound shutdown wait so a stalled C stop call cannot hang app quit.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var resumed = false
            let resumeOnce: @MainActor () -> Void = {
                guard !resumed else { return }
                resumed = true
                continuation.resume()
            }
            Task { @MainActor in
                await handler()
                resumeOnce()
            }
            Task { @MainActor in
                try? await Task.sleep(for: timeout)
                resumeOnce()
            }
        }

        presentation = nil
        activeStreamID = nil
    }
}

@MainActor
final class StarlightMacAppDelegate: NSObject, NSApplicationDelegate {
    weak var windowCoordinator: MacStreamWindowCoordinator?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let coordinator = windowCoordinator, coordinator.hasActiveSession else {
            return .terminateNow
        }
        coordinator.prepareForTermination()
        Task { @MainActor in
            await coordinator.disconnectForTermination(timeout: .seconds(2))
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
