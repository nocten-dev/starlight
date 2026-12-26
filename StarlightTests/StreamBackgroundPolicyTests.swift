import AVFoundation
import AVKit
import CoreMedia
import Foundation
import XCTest
@testable import Starlight

final class StreamBackgroundPolicyTests: XCTestCase {
    func testBackgroundWithPiPEnabledAndSupportedWaitsForAutomaticPiP() {
        let action = StreamBackgroundPolicy.onDidEnterBackground(
            isStreaming: true,
            isConnecting: false,
            pipEnabled: true,
            pipSupported: true,
            isPiPActive: false,
            isPiPPossible: true,
            externalDisplayActive: false,
            gracePeriod: .seconds60
        )
        XCTAssertEqual(action, .waitForAutomaticPiP(fallbackGraceSeconds: 60))
    }

    func testBackgroundWhenPiPAlreadyActiveStaysInPiP() {
        let action = StreamBackgroundPolicy.onDidEnterBackground(
            isStreaming: true,
            isConnecting: false,
            pipEnabled: true,
            pipSupported: true,
            isPiPActive: true,
            isPiPPossible: true,
            externalDisplayActive: false,
            gracePeriod: .seconds60
        )
        XCTAssertEqual(action, .enterPictureInPicture)
    }

    func testBackgroundWithPiPOffEntersGracePeriodOrDisconnectsWhenGraceOff() {
        let withGrace = StreamBackgroundPolicy.onDidEnterBackground(
            isStreaming: true,
            isConnecting: false,
            pipEnabled: false,
            pipSupported: true,
            isPiPActive: false,
            isPiPPossible: true,
            externalDisplayActive: false,
            gracePeriod: .seconds60
        )
        XCTAssertEqual(withGrace, .enterGracePeriod(seconds: 60))

        let noGrace = StreamBackgroundPolicy.onDidEnterBackground(
            isStreaming: true,
            isConnecting: false,
            pipEnabled: false,
            pipSupported: true,
            isPiPActive: false,
            isPiPPossible: true,
            externalDisplayActive: false,
            gracePeriod: .off
        )
        XCTAssertEqual(noGrace, .disconnectImmediately)
    }

    func testBackgroundWithPiPUnsupportedOrNotPossibleEntersGracePeriod() {
        let unsupported = StreamBackgroundPolicy.onDidEnterBackground(
            isStreaming: true,
            isConnecting: false,
            pipEnabled: true,
            pipSupported: false,
            isPiPActive: false,
            isPiPPossible: false,
            externalDisplayActive: false,
            gracePeriod: .seconds120
        )
        XCTAssertEqual(unsupported, .enterGracePeriod(seconds: 120))

        let notPossible = StreamBackgroundPolicy.onDidEnterBackground(
            isStreaming: true,
            isConnecting: false,
            pipEnabled: true,
            pipSupported: true,
            isPiPActive: false,
            isPiPPossible: false,
            externalDisplayActive: false,
            gracePeriod: .seconds30
        )
        XCTAssertEqual(notPossible, .enterGracePeriod(seconds: 30))
    }

    func testPiPRefusedInBackgroundFallsBackToGracePeriodOrDisconnect() {
        XCTAssertEqual(
            StreamBackgroundPolicy.onPiPRefused(isInBackground: true, isStreaming: true, gracePeriod: .seconds60),
            .enterGracePeriod(seconds: 60)
        )
        XCTAssertEqual(
            StreamBackgroundPolicy.onPiPRefused(isInBackground: true, isStreaming: true, gracePeriod: .off),
            .disconnectImmediately
        )
        XCTAssertEqual(
            StreamBackgroundPolicy.onPiPRefused(isInBackground: false, isStreaming: true, gracePeriod: .seconds60),
            .keepForeground
        )
    }

    func testPiPStopDistinguishesRestoreFromClose() {
        XCTAssertEqual(
            StreamBackgroundPolicy.onPiPStopped(wasRestoring: true, sceneIsForeground: false),
            .resumeForeground
        )
        XCTAssertEqual(
            StreamBackgroundPolicy.onPiPStopped(wasRestoring: false, sceneIsForeground: true),
            .resumeForeground
        )
        XCTAssertEqual(
            StreamBackgroundPolicy.onPiPStopped(wasRestoring: false, sceneIsForeground: false),
            .disconnectFromPiPClose
        )
    }

    func testGracePeriodExpiryAndReturnToForeground() {
        XCTAssertEqual(
            StreamBackgroundPolicy.onGracePeriodExpired(isPiPActive: false),
            .disconnectAfterGrace
        )
        XCTAssertEqual(
            StreamBackgroundPolicy.onGracePeriodExpired(isPiPActive: true),
            .enterPictureInPicture
        )
        XCTAssertEqual(
            StreamBackgroundPolicy.onReturnToForeground(mode: .gracePeriod),
            .resumeForeground
        )
        XCTAssertEqual(
            StreamBackgroundPolicy.onReturnToForeground(mode: .pictureInPicture),
            .resumeForeground
        )
        XCTAssertEqual(
            StreamBackgroundPolicy.onReturnToForeground(mode: .endedAfterGrace),
            .keepForeground
        )
    }

    func testExternalDisplayKeepsForegroundOnBackground() {
        let action = StreamBackgroundPolicy.onDidEnterBackground(
            isStreaming: true,
            isConnecting: false,
            pipEnabled: true,
            pipSupported: true,
            isPiPActive: false,
            isPiPPossible: true,
            externalDisplayActive: true,
            gracePeriod: .seconds60
        )
        XCTAssertEqual(action, .keepForeground)
    }

    func testInputPolicyInPiPAndGracePeriod() {
        let pipWithPad = StreamBackgroundPolicy.inputPolicy(mode: .pictureInPicture, hasPhysicalController: true)
        XCTAssertFalse(pipWithPad.allowTouch)
        XCTAssertFalse(pipWithPad.allowOnScreenGamepad)
        XCTAssertFalse(pipWithPad.allowHardwareKeyboardMouse)
        XCTAssertTrue(pipWithPad.allowPhysicalController)

        let pipNoPad = StreamBackgroundPolicy.inputPolicy(mode: .pictureInPicture, hasPhysicalController: false)
        XCTAssertFalse(pipNoPad.allowPhysicalController)

        let grace = StreamBackgroundPolicy.inputPolicy(mode: .gracePeriod, hasPhysicalController: true)
        XCTAssertFalse(grace.allowTouch)
        XCTAssertFalse(grace.allowOnScreenGamepad)
        XCTAssertFalse(grace.allowHardwareKeyboardMouse)
        XCTAssertFalse(grace.allowPhysicalController)
    }

    func testPiPPlaybackDelegateValuesReportLiveInfiniteStream() {
        XCTAssertFalse(StreamPiPPlaybackValues.isPlaybackPaused(isStreaming: true))
        XCTAssertTrue(StreamPiPPlaybackValues.isPlaybackPaused(isStreaming: false))

        let liveRange = StreamPiPPlaybackValues.timeRange(isStreaming: true)
        XCTAssertTrue(liveRange.isValid)
        XCTAssertEqual(liveRange.start, .zero)
        XCTAssertTrue(liveRange.duration.isPositiveInfinity)

        let idleRange = StreamPiPPlaybackValues.timeRange(isStreaming: false)
        XCTAssertFalse(idleRange.isValid)

        XCTAssertFalse(StreamPiPPlaybackValues.allowsSeeking)
        XCTAssertFalse(StreamPiPPlaybackValues.prohibitsBackgroundAudio)

        XCTAssertTrue(StreamPiPPlaybackValues.allowsAutomaticPiP(pipEnabled: true, pipSupported: true, isStreaming: true, externalDisplayActive: false))
        XCTAssertFalse(StreamPiPPlaybackValues.allowsAutomaticPiP(pipEnabled: false, pipSupported: true, isStreaming: true, externalDisplayActive: false))
        XCTAssertFalse(StreamPiPPlaybackValues.allowsAutomaticPiP(pipEnabled: true, pipSupported: true, isStreaming: false, externalDisplayActive: false))
        XCTAssertFalse(StreamPiPPlaybackValues.allowsAutomaticPiP(pipEnabled: true, pipSupported: true, isStreaming: true, externalDisplayActive: true))
    }

    func testLegacyStreamSettingsDecodePiPAndGracePeriodDefaults() throws {
        let json = """
        {
          "resolution": "fullNative",
          "customWidth": 1920,
          "customHeight": 1080,
          "fps": 60,
          "bitrateKbps": 20000,
          "codec": "auto",
          "enableHDR": false,
          "framePacing": "lowestLatency",
          "videoScaling": "fill",
          "touchMode": "trackpad",
          "onScreenControls": "auto",
          "multiController": true,
          "swapABXYButtons": false,
          "optimizeGameSettings": true,
          "playAudioOnPC": false,
          "audioChannels": "stereo",
          "showStatsOverlay": false
        }
        """
        let decoded = try JSONDecoder().decode(StreamSettings.self, from: Data(json.utf8))
        XCTAssertTrue(decoded.enablePictureInPicture)
        XCTAssertEqual(decoded.backgroundGracePeriod, .seconds60)
    }

    @MainActor
    func testPiPControllerDelegateReportsLiveStreamAndCompletesSkip() {
        let controller = StreamPictureInPictureController()
        let layer = AVSampleBufferDisplayLayer()
        let contentSource = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: layer,
            playbackDelegate: controller
        )
        let avController = AVPictureInPictureController(contentSource: contentSource)

        controller.updateState(isStreaming: true, pipEnabled: true, externalDisplayActive: false)
        XCTAssertFalse(controller.pictureInPictureControllerIsPlaybackPaused(avController))
        let range = controller.pictureInPictureControllerTimeRangeForPlayback(avController)
        XCTAssertTrue(range.isValid)
        XCTAssertTrue(range.duration.isPositiveInfinity)
        XCTAssertFalse(controller.pictureInPictureControllerShouldProhibitBackgroundAudioPlayback(avController))

        let skipCompleted = expectation(description: "skip completion invoked")
        controller.pictureInPictureController(avController, skipByInterval: CMTime(seconds: 15, preferredTimescale: 600)) {
            skipCompleted.fulfill()
        }
        wait(for: [skipCompleted], timeout: 1.0)

        controller.updateState(isStreaming: false, pipEnabled: true, externalDisplayActive: false)
        XCTAssertTrue(controller.pictureInPictureControllerIsPlaybackPaused(avController))
        XCTAssertFalse(controller.pictureInPictureControllerTimeRangeForPlayback(avController).isValid)
    }
}
