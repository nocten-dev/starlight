import CoreMedia
import Foundation

enum StreamBackgroundMode: Equatable, Sendable {
    case foreground
    case pictureInPicture
    case gracePeriod
    case endedAfterGrace
}

enum StreamBackgroundAction: Equatable, Sendable {
    case keepForeground
    case waitForAutomaticPiP(fallbackGraceSeconds: TimeInterval)
    case enterPictureInPicture
    case enterGracePeriod(seconds: TimeInterval)
    case disconnectImmediately
    case resumeForeground
    case disconnectAfterGrace
    case disconnectFromPiPClose
}

struct StreamBackgroundInputPolicy: Equatable, Sendable {
    let allowTouch: Bool
    let allowOnScreenGamepad: Bool
    let allowHardwareKeyboardMouse: Bool
    let allowPhysicalController: Bool
}

enum StreamBackgroundPolicy {
    static let automaticPiPHandoffTimeout: TimeInterval = 1.0

    static func onDidEnterBackground(
        isStreaming: Bool,
        isConnecting: Bool,
        pipEnabled: Bool,
        pipSupported: Bool,
        isPiPActive: Bool,
        isPiPPossible: Bool,
        externalDisplayActive: Bool,
        gracePeriod: BackgroundGracePeriod
    ) -> StreamBackgroundAction {
        if externalDisplayActive {
            return .keepForeground
        }
        if !isStreaming {
            return isConnecting ? .disconnectImmediately : .keepForeground
        }
        if isPiPActive {
            return .enterPictureInPicture
        }
        if pipEnabled && pipSupported && isPiPPossible {
            return .waitForAutomaticPiP(fallbackGraceSeconds: gracePeriod.duration)
        }
        return fallbackAction(gracePeriod: gracePeriod)
    }

    static func onPiPStarted() -> StreamBackgroundAction {
        .enterPictureInPicture
    }

    static func onPiPRefused(
        isInBackground: Bool,
        isStreaming: Bool,
        gracePeriod: BackgroundGracePeriod
    ) -> StreamBackgroundAction {
        guard isInBackground, isStreaming else { return .keepForeground }
        return fallbackAction(gracePeriod: gracePeriod)
    }

    static func onPiPStopped(
        wasRestoring: Bool,
        sceneIsForeground: Bool
    ) -> StreamBackgroundAction {
        if wasRestoring || sceneIsForeground {
            return .resumeForeground
        }
        return .disconnectFromPiPClose
    }

    static func onGracePeriodExpired(isPiPActive: Bool) -> StreamBackgroundAction {
        if isPiPActive {
            return .enterPictureInPicture
        }
        return .disconnectAfterGrace
    }

    static func onReturnToForeground(mode: StreamBackgroundMode) -> StreamBackgroundAction {
        switch mode {
        case .foreground:
            return .keepForeground
        case .pictureInPicture, .gracePeriod:
            return .resumeForeground
        case .endedAfterGrace:
            return .keepForeground
        }
    }

    static func inputPolicy(
        mode: StreamBackgroundMode,
        hasPhysicalController: Bool
    ) -> StreamBackgroundInputPolicy {
        switch mode {
        case .foreground:
            return StreamBackgroundInputPolicy(
                allowTouch: true,
                allowOnScreenGamepad: true,
                allowHardwareKeyboardMouse: true,
                allowPhysicalController: true
            )
        case .pictureInPicture:
            return StreamBackgroundInputPolicy(
                allowTouch: false,
                allowOnScreenGamepad: false,
                allowHardwareKeyboardMouse: false,
                allowPhysicalController: hasPhysicalController
            )
        case .gracePeriod, .endedAfterGrace:
            return StreamBackgroundInputPolicy(
                allowTouch: false,
                allowOnScreenGamepad: false,
                allowHardwareKeyboardMouse: false,
                allowPhysicalController: false
            )
        }
    }

    private static func fallbackAction(gracePeriod: BackgroundGracePeriod) -> StreamBackgroundAction {
        if gracePeriod.duration > 0 {
            return .enterGracePeriod(seconds: gracePeriod.duration)
        }
        return .disconnectImmediately
    }
}

enum StreamPiPPlaybackValues {
    static let allowsSeeking = false
    static let prohibitsBackgroundAudio = false

    static func isPlaybackPaused(isStreaming: Bool) -> Bool {
        !isStreaming
    }

    static func timeRange(isStreaming: Bool) -> CMTimeRange {
        guard isStreaming else { return .invalid }
        return CMTimeRange(start: .zero, duration: .positiveInfinity)
    }

    static func allowsAutomaticPiP(
        pipEnabled: Bool,
        pipSupported: Bool,
        isStreaming: Bool,
        externalDisplayActive: Bool
    ) -> Bool {
        pipEnabled && pipSupported && isStreaming && !externalDisplayActive
    }
}
