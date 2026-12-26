import CoreGraphics
import Foundation
import StarlightCore

enum MacStreamWindowID {
    static let stream = "stream"
}

enum MacStreamPresentation: Equatable, Sendable {
    case mainWindow
    case separateWindow
}

enum MacStreamStartAction: Equatable, Sendable {
    case launch
    case resume
    case focusExistingStream
    case confirmSwitchHostApp(runningTitle: String)
    case confirmReplaceActiveStream(
        activeHostName: String,
        activeAppTitle: String,
        quitsActiveHostApp: Bool,
        quitsTargetHostApp: String?
    )
}

struct MacStreamReplacementPrompt: Equatable, Sendable {
    let title: String
    let message: String
    let confirmButtonTitle: String
    let isDestructive: Bool
}

enum MacStreamWindowPolicy {
    static let minimumWindowSize = CGSize(width: 640, height: 360)
    static let fallbackWindowSize = CGSize(width: 1280, height: 720)

    static func presentation(openInNewWindow: Bool) -> MacStreamPresentation {
        openInNewWindow ? .separateWindow : .mainWindow
    }

    static func showsStreamInMainWindow(
        hasActiveStream: Bool,
        presentation: MacStreamPresentation?
    ) -> Bool {
        hasActiveStream && presentation == .mainWindow
    }

    static func showsLibraryInMainWindow(
        hasActiveStream: Bool,
        presentation: MacStreamPresentation?
    ) -> Bool {
        !showsStreamInMainWindow(hasActiveStream: hasActiveStream, presentation: presentation)
    }

    static func targetStreamPixelSize(
        settings: StreamSettings,
        screenNativePixels: CGSize,
        screenSafeAreaPixels: CGSize
    ) -> CGSize {
        let dims = settings.resolution.dimensions(
            nativeSize: screenNativePixels,
            safeAreaSize: screenSafeAreaPixels,
            customWidth: settings.customWidth,
            customHeight: settings.customHeight
        )
        return CGSize(width: dims.width, height: dims.height)
    }

    static func initialWindowSize(
        streamPixelSize: CGSize,
        backingScale: CGFloat,
        visibleScreenSize: CGSize
    ) -> CGSize {
        let scale = max(1, backingScale)
        var desired: CGSize
        if streamPixelSize.width > 0, streamPixelSize.height > 0 {
            desired = CGSize(
                width: streamPixelSize.width / scale,
                height: streamPixelSize.height / scale
            )
        } else {
            desired = fallbackWindowSize
        }

        if desired.width < minimumWindowSize.width || desired.height < minimumWindowSize.height {
            let upScale = max(
                minimumWindowSize.width / max(desired.width, 1),
                minimumWindowSize.height / max(desired.height, 1)
            )
            desired = CGSize(width: desired.width * upScale, height: desired.height * upScale)
        }

        if visibleScreenSize.width > 0, visibleScreenSize.height > 0 {
            let downScale = min(
                1,
                min(visibleScreenSize.width / desired.width, visibleScreenSize.height / desired.height)
            )
            desired = CGSize(width: desired.width * downScale, height: desired.height * downScale)
        }

        return CGSize(width: desired.width.rounded(), height: desired.height.rounded())
    }

    static func startAction(
        activeStream: ActiveStreamContext?,
        targetHost: Host,
        targetApp: StreamApp,
        targetApps: [StreamApp]
    ) -> MacStreamStartAction {
        if let active = activeStream {
            if active.host.id == targetHost.id && active.app.id == targetApp.id {
                return .focusExistingStream
            }
            let sameHost = active.host.id == targetHost.id
            let targetRunning: String?
            if sameHost {
                targetRunning = nil
            } else if case .switchApps(let runningTitle) = MacRunningSessionPolicy.decision(
                host: targetHost,
                app: targetApp,
                apps: targetApps
            ) {
                targetRunning = runningTitle
            } else {
                targetRunning = nil
            }
            return .confirmReplaceActiveStream(
                activeHostName: active.host.name,
                activeAppTitle: active.app.title,
                quitsActiveHostApp: sameHost,
                quitsTargetHostApp: targetRunning
            )
        }

        switch MacRunningSessionPolicy.decision(host: targetHost, app: targetApp, apps: targetApps) {
        case .launch:
            return .launch
        case .resume:
            return .resume
        case .switchApps(let runningTitle):
            return .confirmSwitchHostApp(runningTitle: runningTitle)
        }
    }

    static func replacementPrompt(
        activeHostName: String,
        activeAppTitle: String,
        targetHostName: String,
        targetAppTitle: String,
        quitsActiveHostApp: Bool,
        quitsTargetHostApp: String?
    ) -> MacStreamReplacementPrompt {
        if quitsActiveHostApp {
            return MacStreamReplacementPrompt(
                title: "Quit \(activeAppTitle) and start \(targetAppTitle)?",
                message: "Starlight runs one stream at a time. Quitting closes \(activeAppTitle) on \(activeHostName), and any unsaved progress there will be lost.",
                confirmButtonTitle: "Quit and Start \(targetAppTitle)",
                isDestructive: true
            )
        }
        if let targetRunning = quitsTargetHostApp {
            return MacStreamReplacementPrompt(
                title: "Disconnect \(activeAppTitle) and start \(targetAppTitle)?",
                message: "Starlight runs one stream at a time. This disconnects \(activeAppTitle) on \(activeHostName) and quits \(targetRunning) on \(targetHostName), where any unsaved progress will be lost.",
                confirmButtonTitle: "Disconnect, Quit, and Start \(targetAppTitle)",
                isDestructive: true
            )
        }
        return MacStreamReplacementPrompt(
            title: "Disconnect \(activeAppTitle) and start \(targetAppTitle)?",
            message: "Starlight runs one stream at a time. Disconnecting ends your stream of \(activeAppTitle) on \(activeHostName) and opens \(targetAppTitle) on \(targetHostName).",
            confirmButtonTitle: "Disconnect and Start \(targetAppTitle)",
            isDestructive: false
        )
    }
}
