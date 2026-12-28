import AVFoundation
import AVKit
import CoreMedia
import Foundation

#if os(iOS)
@MainActor
public final class StreamPictureInPictureController: NSObject, AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate {
    public var onPiPWillStart: (() -> Void)?
    public var onPiPDidStart: (() -> Void)?
    public var onPiPFailedToStart: (() -> Void)?
    public var onPiPRestoreRequested: (() -> Void)?
    public var onPiPDidStop: ((Bool) -> Void)?

    private var pipController: AVPictureInPictureController?
    private weak var attachedLayer: AVSampleBufferDisplayLayer?
    private var isStreaming = false
    private var pipEnabled = true
    private var externalDisplayActive = false
    private var restoringToFullScreen = false

    public var isSupported: Bool {
        AVPictureInPictureController.isPictureInPictureSupported()
    }

    public var isActive: Bool {
        pipController?.isPictureInPictureActive ?? false
    }

    public var isPossible: Bool {
        pipController?.isPictureInPicturePossible ?? false
    }

    public func attach(displayLayer: AVSampleBufferDisplayLayer?) {
        if displayLayer === attachedLayer {
            updateControllerState()
            return
        }

        if let existing = pipController {
            existing.canStartPictureInPictureAutomaticallyFromInline = false
            existing.delegate = nil
            if existing.isPictureInPictureActive {
                restoringToFullScreen = true
                existing.stopPictureInPicture()
            }
            pipController = nil
        }

        attachedLayer = displayLayer
        guard let displayLayer, isSupported else { return }

        let contentSource = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: contentSource)
        controller.delegate = self
        controller.requiresLinearPlayback = true
        pipController = controller
        updateControllerState()
    }

    public func updateState(isStreaming: Bool, pipEnabled: Bool, externalDisplayActive: Bool) {
        self.isStreaming = isStreaming
        self.pipEnabled = pipEnabled
        self.externalDisplayActive = externalDisplayActive
        updateControllerState()
    }

    public func stopForForegroundRestore() {
        guard let pipController, pipController.isPictureInPictureActive else { return }
        restoringToFullScreen = true
        pipController.stopPictureInPicture()
    }

    public func teardown() {
        isStreaming = false
        if let existing = pipController {
            existing.canStartPictureInPictureAutomaticallyFromInline = false
            existing.delegate = nil
            if existing.isPictureInPictureActive {
                restoringToFullScreen = true
                existing.stopPictureInPicture()
            }
            pipController = nil
        }
        attachedLayer = nil
        restoringToFullScreen = false
    }

    private func updateControllerState() {
        let allowAuto = StreamPiPPlaybackValues.allowsAutomaticPiP(
            pipEnabled: pipEnabled,
            pipSupported: isSupported,
            isStreaming: isStreaming,
            externalDisplayActive: externalDisplayActive
        )
        if allowAuto {
            ensurePlaybackAudioSession()
        }
        pipController?.canStartPictureInPictureAutomaticallyFromInline = allowAuto
        pipController?.invalidatePlaybackState()
    }

    private func ensurePlaybackAudioSession() {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback {
            try? session.setCategory(.playback, mode: .default, options: [])
            try? session.setActive(true)
        }
    }

    // MARK: - AVPictureInPictureSampleBufferPlaybackDelegate

    public nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        setPlaying playing: Bool
    ) {
        // Live streams do not pause on the host; keep PiP controls showing playing.
        MainActor.assumeIsolated {
            self.pipController?.invalidatePlaybackState()
        }
    }

    public nonisolated func pictureInPictureControllerTimeRangeForPlayback(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> CMTimeRange {
        MainActor.assumeIsolated {
            StreamPiPPlaybackValues.timeRange(isStreaming: isStreaming)
        }
    }

    public nonisolated func pictureInPictureControllerIsPlaybackPaused(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> Bool {
        MainActor.assumeIsolated {
            StreamPiPPlaybackValues.isPlaybackPaused(isStreaming: isStreaming)
        }
    }

    public nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {}

    public nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping () -> Void
    ) {
        completionHandler()
    }

    public nonisolated func pictureInPictureControllerShouldProhibitBackgroundAudioPlayback(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> Bool {
        StreamPiPPlaybackValues.prohibitsBackgroundAudio
    }

    // MARK: - AVPictureInPictureControllerDelegate

    public nonisolated func pictureInPictureControllerWillStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.restoringToFullScreen = false
            self.onPiPWillStart?()
        }
    }

    public nonisolated func pictureInPictureControllerDidStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        Task { @MainActor [weak self] in
            self?.onPiPDidStart?()
        }
    }

    public nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: any Error
    ) {
        Task { @MainActor [weak self] in
            self?.onPiPFailedToStart?()
        }
    }

    public nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        MainActor.assumeIsolated {
            self.restoringToFullScreen = true
            self.onPiPRestoreRequested?()
        }
        completionHandler(true)
    }

    public nonisolated func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let wasRestoring = self.restoringToFullScreen
            self.restoringToFullScreen = false
            self.onPiPDidStop?(wasRestoring)
        }
    }
}
#else
@MainActor
public final class StreamPictureInPictureController {
    public var onPiPWillStart: (() -> Void)?
    public var onPiPDidStart: (() -> Void)?
    public var onPiPFailedToStart: (() -> Void)?
    public var onPiPRestoreRequested: (() -> Void)?
    public var onPiPDidStop: ((Bool) -> Void)?

    public init() {}

    public var isSupported: Bool { false }
    public var isActive: Bool { false }
    public var isPossible: Bool { false }

    public func attach(displayLayer: AVSampleBufferDisplayLayer?) {}
    public func updateState(isStreaming: Bool, pipEnabled: Bool, externalDisplayActive: Bool) {}
    public func stopForForegroundRestore() {}
    public func teardown() {}
}
#endif
