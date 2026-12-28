import CoreMedia
import Foundation

public enum StreamBackgroundMode: Equatable, Sendable {
    case foreground
    case pictureInPicture
    case gracePeriod
    case endedAfterGrace
}

public enum StreamBackgroundAction: Equatable, Sendable {
    case keepForeground
    case waitForAutomaticPiP(fallbackGraceSeconds: TimeInterval)
    case enterPictureInPicture
    case enterGracePeriod(seconds: TimeInterval)
    case disconnectImmediately
    case resumeForeground
    case disconnectAfterGrace
    case disconnectFromPiPClose
}

public struct StreamBackgroundInputPolicy: Equatable, Sendable {
    public let allowTouch: Bool
    public let allowOnScreenGamepad: Bool
    public let allowHardwareKeyboardMouse: Bool
    public let allowPhysicalController: Bool

    public init(
        allowTouch: Bool,
        allowOnScreenGamepad: Bool,
        allowHardwareKeyboardMouse: Bool,
        allowPhysicalController: Bool
    ) {
        self.allowTouch = allowTouch
        self.allowOnScreenGamepad = allowOnScreenGamepad
        self.allowHardwareKeyboardMouse = allowHardwareKeyboardMouse
        self.allowPhysicalController = allowPhysicalController
    }
}

public enum StreamBackgroundPolicy {
    public static let automaticPiPHandoffTimeout: TimeInterval = 1.0

    public static func onDidEnterBackground(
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

    public static func onPiPStarted() -> StreamBackgroundAction {
        .enterPictureInPicture
    }

    public static func onPiPRefused(
        isInBackground: Bool,
        isStreaming: Bool,
        gracePeriod: BackgroundGracePeriod
    ) -> StreamBackgroundAction {
        guard isInBackground, isStreaming else { return .keepForeground }
        return fallbackAction(gracePeriod: gracePeriod)
    }

    public static func onPiPStopped(
        wasRestoring: Bool,
        sceneIsForeground: Bool
    ) -> StreamBackgroundAction {
        if wasRestoring || sceneIsForeground {
            return .resumeForeground
        }
        return .disconnectFromPiPClose
    }

    public static func onGracePeriodExpired(isPiPActive: Bool) -> StreamBackgroundAction {
        if isPiPActive {
            return .enterPictureInPicture
        }
        return .disconnectAfterGrace
    }

    public static func onReturnToForeground(mode: StreamBackgroundMode) -> StreamBackgroundAction {
        switch mode {
        case .foreground:
            return .keepForeground
        case .pictureInPicture, .gracePeriod:
            return .resumeForeground
        case .endedAfterGrace:
            return .keepForeground
        }
    }

    public static func inputPolicy(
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

public enum StreamPiPPlaybackValues {
    public static let allowsSeeking = false
    public static let prohibitsBackgroundAudio = false

    public static func isPlaybackPaused(isStreaming: Bool) -> Bool {
        !isStreaming
    }

    public static func timeRange(isStreaming: Bool) -> CMTimeRange {
        guard isStreaming else { return .invalid }
        return CMTimeRange(start: .zero, duration: .positiveInfinity)
    }

    public static func allowsAutomaticPiP(
        pipEnabled: Bool,
        pipSupported: Bool,
        isStreaming: Bool,
        externalDisplayActive: Bool
    ) -> Bool {
        pipEnabled && pipSupported && isStreaming && !externalDisplayActive
    }
}
