import CoreGraphics
import StarlightCore
import XCTest
@testable import Starlight

final class MacStreamWindowPolicyTests: XCTestCase {
    func testRoutingDefaultsToMainWindowAndSwitchesWhenEnabled() {
        XCTAssertEqual(
            MacStreamWindowPolicy.presentation(openInNewWindow: StreamSettings.default.openStreamInNewWindow),
            .mainWindow
        )
        XCTAssertEqual(MacStreamWindowPolicy.presentation(openInNewWindow: false), .mainWindow)
        XCTAssertEqual(MacStreamWindowPolicy.presentation(openInNewWindow: true), .separateWindow)

        XCTAssertTrue(MacStreamWindowPolicy.showsStreamInMainWindow(hasActiveStream: true, presentation: .mainWindow))
        XCTAssertFalse(MacStreamWindowPolicy.showsLibraryInMainWindow(hasActiveStream: true, presentation: .mainWindow))

        XCTAssertFalse(MacStreamWindowPolicy.showsStreamInMainWindow(hasActiveStream: true, presentation: .separateWindow))
        XCTAssertTrue(MacStreamWindowPolicy.showsLibraryInMainWindow(hasActiveStream: true, presentation: .separateWindow))

        XCTAssertFalse(MacStreamWindowPolicy.showsStreamInMainWindow(hasActiveStream: false, presentation: .mainWindow))
        XCTAssertTrue(MacStreamWindowPolicy.showsLibraryInMainWindow(hasActiveStream: false, presentation: nil))
    }

    func testInitialWindowSizeMatchesStreamAndClampsToScreenAndMinimum() {
        let screen = CGSize(width: 1512, height: 910)

        let p1080 = MacStreamWindowPolicy.initialWindowSize(
            streamPixelSize: CGSize(width: 1920, height: 1080),
            backingScale: 2,
            visibleScreenSize: screen
        )
        XCTAssertEqual(p1080, CGSize(width: 960, height: 540))

        let p1440 = MacStreamWindowPolicy.initialWindowSize(
            streamPixelSize: CGSize(width: 2560, height: 1440),
            backingScale: 2,
            visibleScreenSize: screen
        )
        XCTAssertEqual(p1440, CGSize(width: 1280, height: 720))

        // 4K at 2x is 1920x1080 pt, which scales down proportionally to fit the screen.
        let p4k = MacStreamWindowPolicy.initialWindowSize(
            streamPixelSize: CGSize(width: 3840, height: 2160),
            backingScale: 2,
            visibleScreenSize: screen
        )
        XCTAssertEqual(p4k.width, 1512, accuracy: 1)
        XCTAssertEqual(p4k.height, 851, accuracy: 1)

        // 360p at 2x (320x180 pt) scales up to the minimum window size while keeping 16:9.
        let p360 = MacStreamWindowPolicy.initialWindowSize(
            streamPixelSize: CGSize(width: 640, height: 360),
            backingScale: 2,
            visibleScreenSize: screen
        )
        XCTAssertEqual(p360, CGSize(width: 640, height: 360))

        // 4:3 small stream preserves aspect when scaled up to the minimum height/width.
        let small4x3 = MacStreamWindowPolicy.initialWindowSize(
            streamPixelSize: CGSize(width: 640, height: 480),
            backingScale: 2,
            visibleScreenSize: screen
        )
        XCTAssertEqual(small4x3, CGSize(width: 640, height: 480))

        // Non-Retina 1080p clamps cleanly into the visible frame.
        let nonRetina = MacStreamWindowPolicy.initialWindowSize(
            streamPixelSize: CGSize(width: 1920, height: 1080),
            backingScale: 1,
            visibleScreenSize: CGSize(width: 1920, height: 1010)
        )
        XCTAssertLessThanOrEqual(nonRetina.width, 1920)
        XCTAssertEqual(nonRetina.height, 1010, accuracy: 1)
        XCTAssertEqual(nonRetina.width / nonRetina.height, 16.0 / 9.0, accuracy: 0.01)

        // Zero size falls back cleanly.
        let fallback = MacStreamWindowPolicy.initialWindowSize(
            streamPixelSize: .zero,
            backingScale: 2,
            visibleScreenSize: screen
        )
        XCTAssertEqual(fallback, CGSize(width: 1280, height: 720))
    }

    func testTargetStreamPixelSizeRespectsSafeAreaAndFixedPresets() {
        let native = CGSize(width: 3024, height: 1964)
        let safe = CGSize(width: 3024, height: 1890)

        var safeSettings = StreamSettings.default
        safeSettings.resolution = .safeArea
        XCTAssertEqual(
            MacStreamWindowPolicy.targetStreamPixelSize(
                settings: safeSettings,
                screenNativePixels: native,
                screenSafeAreaPixels: safe
            ),
            CGSize(width: 3024, height: 1888)
        )

        var presetSettings = StreamSettings.default
        presetSettings.resolution = .p1080
        XCTAssertEqual(
            MacStreamWindowPolicy.targetStreamPixelSize(
                settings: presetSettings,
                screenNativePixels: native,
                screenSafeAreaPixels: safe
            ),
            CGSize(width: 1920, height: 1080)
        )
    }

    func testOneStreamRuleMatchesHostBusyAndActiveStreamCases() {
        let steam = StreamApp(id: 101, title: "Steam")
        let hades = StreamApp(id: 102, title: "Hades II")
        let cyberpunk = StreamApp(id: 201, title: "Cyberpunk 2077")
        let elden = StreamApp(id: 202, title: "Elden Ring")

        let deskIdle = Host(name: "Desk PC", address: "192.0.2.10", isPaired: true, currentGameId: 0, state: .online)
        let deskStreaming = Host(name: "Desk PC", address: "192.0.2.10", isPaired: true, currentGameId: 101, state: .online)
        let studioIdle = Host(name: "Studio Rig", address: "192.0.2.20", isPaired: true, currentGameId: 0, state: .online)
        let studioBusy = Host(name: "Studio Rig", address: "192.0.2.20", isPaired: true, currentGameId: 202, state: .online)

        // No active stream: falls back to host running-session policy.
        XCTAssertEqual(
            MacStreamWindowPolicy.startAction(activeStream: nil, targetHost: deskIdle, targetApp: steam, targetApps: [steam, hades]),
            .launch
        )
        XCTAssertEqual(
            MacStreamWindowPolicy.startAction(activeStream: nil, targetHost: deskStreaming, targetApp: steam, targetApps: [steam, hades]),
            .resume
        )
        XCTAssertEqual(
            MacStreamWindowPolicy.startAction(activeStream: nil, targetHost: deskStreaming, targetApp: hades, targetApps: [steam, hades]),
            .confirmSwitchHostApp(runningTitle: "Steam")
        )

        // Active stream on Desk PC (Steam):
        let active = ActiveStreamContext(host: deskStreaming, app: steam, isResume: false)

        // Clicking the currently streaming app focuses the existing stream window.
        XCTAssertEqual(
            MacStreamWindowPolicy.startAction(activeStream: active, targetHost: deskStreaming, targetApp: steam, targetApps: [steam, hades]),
            .focusExistingStream
        )

        // Clicking a different app on the same host asks to quit the running app and switch.
        XCTAssertEqual(
            MacStreamWindowPolicy.startAction(activeStream: active, targetHost: deskStreaming, targetApp: hades, targetApps: [steam, hades]),
            .confirmReplaceActiveStream(
                activeHostName: "Desk PC",
                activeAppTitle: "Steam",
                quitsActiveHostApp: true,
                quitsTargetHostApp: nil
            )
        )

        // Clicking an app on another idle host asks to disconnect the active stream first.
        XCTAssertEqual(
            MacStreamWindowPolicy.startAction(activeStream: active, targetHost: studioIdle, targetApp: cyberpunk, targetApps: [cyberpunk, elden]),
            .confirmReplaceActiveStream(
                activeHostName: "Desk PC",
                activeAppTitle: "Steam",
                quitsActiveHostApp: false,
                quitsTargetHostApp: nil
            )
        )

        // Clicking an app on another busy host asks to disconnect active stream and quit the other host's app.
        XCTAssertEqual(
            MacStreamWindowPolicy.startAction(activeStream: active, targetHost: studioBusy, targetApp: cyberpunk, targetApps: [cyberpunk, elden]),
            .confirmReplaceActiveStream(
                activeHostName: "Desk PC",
                activeAppTitle: "Steam",
                quitsActiveHostApp: false,
                quitsTargetHostApp: "Elden Ring"
            )
        )

        // Resuming the already-running app on another host only disconnects the active stream.
        XCTAssertEqual(
            MacStreamWindowPolicy.startAction(activeStream: active, targetHost: studioBusy, targetApp: elden, targetApps: [cyberpunk, elden]),
            .confirmReplaceActiveStream(
                activeHostName: "Desk PC",
                activeAppTitle: "Steam",
                quitsActiveHostApp: false,
                quitsTargetHostApp: nil
            )
        )
    }

    func testReplacementPromptCopyCoversSameHostAndCrossHostSwitches() {
        let sameHost = MacStreamWindowPolicy.replacementPrompt(
            activeHostName: "Desk PC",
            activeAppTitle: "Steam",
            targetHostName: "Desk PC",
            targetAppTitle: "Hades II",
            quitsActiveHostApp: true,
            quitsTargetHostApp: nil
        )
        XCTAssertEqual(sameHost.title, "Quit Steam and start Hades II?")
        XCTAssertEqual(sameHost.confirmButtonTitle, "Quit and Start Hades II")
        XCTAssertTrue(sameHost.isDestructive)

        let crossHost = MacStreamWindowPolicy.replacementPrompt(
            activeHostName: "Desk PC",
            activeAppTitle: "Steam",
            targetHostName: "Studio Rig",
            targetAppTitle: "Cyberpunk 2077",
            quitsActiveHostApp: false,
            quitsTargetHostApp: nil
        )
        XCTAssertEqual(crossHost.title, "Disconnect Steam and start Cyberpunk 2077?")
        XCTAssertEqual(crossHost.confirmButtonTitle, "Disconnect and Start Cyberpunk 2077")
        XCTAssertFalse(crossHost.isDestructive)

        let crossHostBusy = MacStreamWindowPolicy.replacementPrompt(
            activeHostName: "Desk PC",
            activeAppTitle: "Steam",
            targetHostName: "Studio Rig",
            targetAppTitle: "Cyberpunk 2077",
            quitsActiveHostApp: false,
            quitsTargetHostApp: "Elden Ring"
        )
        XCTAssertEqual(crossHostBusy.title, "Disconnect Steam and start Cyberpunk 2077?")
        XCTAssertTrue(crossHostBusy.message.contains("Elden Ring"))
        XCTAssertTrue(crossHostBusy.isDestructive)
    }
}
