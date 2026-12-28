import AppKit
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
        safeSettings.resolution = .fullNative
        safeSettings.shape = .fit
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
        presetSettings.shape = .widescreen
        XCTAssertEqual(
            MacStreamWindowPolicy.targetStreamPixelSize(
                settings: presetSettings,
                screenNativePixels: native,
                screenSafeAreaPixels: safe
            ),
            CGSize(width: 1920, height: 1080)
        )
        presetSettings.shape = .whole
        XCTAssertEqual(
            MacStreamWindowPolicy.targetStreamPixelSize(
                settings: presetSettings,
                screenNativePixels: native,
                screenSafeAreaPixels: safe
            ),
            CGSize(width: 1656, height: 1080)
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

    @MainActor
    func testCoordinatorRoutesAndLatchesPresentationUntilStreamEnds() {
        let coordinator = MacStreamWindowCoordinator()
        let host = Host(name: "Desk PC", address: "192.0.2.10", isPaired: true, state: .online)
        let app = StreamApp(id: 101, title: "Steam")
        let first = ActiveStreamContext(host: host, app: app, isResume: false)

        var openCount = 0
        var dismissCount = 0

        coordinator.beginStream(
            first,
            openInNewWindow: false,
            openStreamWindow: { openCount += 1 },
            dismissStreamWindow: { dismissCount += 1 }
        )
        XCTAssertEqual(coordinator.presentation, .mainWindow)
        XCTAssertTrue(coordinator.showsStreamInMainWindow(hasActiveStream: true))
        XCTAssertFalse(coordinator.showsLibraryInMainWindow(hasActiveStream: true))
        XCTAssertEqual(openCount, 0)

        // Changing the setting while streaming does not re-route the already-active stream.
        coordinator.syncExternalStream(
            first,
            openInNewWindow: true,
            openStreamWindow: { openCount += 1 },
            dismissStreamWindow: { dismissCount += 1 }
        )
        XCTAssertEqual(coordinator.presentation, .mainWindow)
        XCTAssertEqual(openCount, 0)

        coordinator.clearStream(ifMatches: first.id)
        XCTAssertNil(coordinator.presentation)
        XCTAssertTrue(coordinator.showsLibraryInMainWindow(hasActiveStream: false))

        let second = ActiveStreamContext(host: host, app: app, isResume: false)
        coordinator.beginStream(
            second,
            openInNewWindow: true,
            openStreamWindow: { openCount += 1 },
            dismissStreamWindow: { dismissCount += 1 }
        )
        XCTAssertEqual(coordinator.presentation, .separateWindow)
        XCTAssertFalse(coordinator.showsStreamInMainWindow(hasActiveStream: true))
        XCTAssertTrue(coordinator.showsLibraryInMainWindow(hasActiveStream: true))
        XCTAssertEqual(openCount, 1)

        // Switching to a main-window stream dismisses the separate window.
        let third = ActiveStreamContext(host: host, app: app, isResume: false)
        coordinator.beginStream(
            third,
            openInNewWindow: false,
            openStreamWindow: { openCount += 1 },
            dismissStreamWindow: { dismissCount += 1 }
        )
        XCTAssertEqual(coordinator.presentation, .mainWindow)
        XCTAssertEqual(dismissCount, 1)
    }

    @MainActor
    func testCoordinatorTerminationDisconnectsCleanlyAndRespectsTimeout() async {
        let coordinator = MacStreamWindowCoordinator()
        let delegate = StarlightMacAppDelegate()
        delegate.windowCoordinator = coordinator
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateNow)

        let streamID = UUID()
        var prepared = false
        var disconnected = false
        coordinator.registerSession(
            streamID: streamID,
            onPrepareForTermination: { prepared = true },
            onDisconnectAndWait: { disconnected = true },
            onQuitAndDisconnect: { nil }
        )
        XCTAssertTrue(coordinator.hasActiveSession)

        coordinator.prepareForTermination()
        XCTAssertTrue(prepared)
        XCTAssertTrue(coordinator.isTerminating)

        await coordinator.disconnectForTermination(timeout: .seconds(1))
        XCTAssertTrue(disconnected)
        XCTAssertFalse(coordinator.hasActiveSession)
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateNow)

        // A stalled disconnect yields once the timeout elapses instead of hanging quit.
        let stalledID = UUID()
        coordinator.registerSession(
            streamID: stalledID,
            onPrepareForTermination: {},
            onDisconnectAndWait: {
                try? await Task.sleep(for: .seconds(5))
            },
            onQuitAndDisconnect: { nil }
        )
        let start = ContinuousClock.now
        await coordinator.disconnectForTermination(timeout: .milliseconds(50))
        let elapsed = start.duration(to: .now)
        XCTAssertLessThan(elapsed, .seconds(1))
        XCTAssertFalse(coordinator.hasActiveSession)
    }

    @MainActor
    func testCoordinatorReplacementEndsActiveStreamBeforeStartingNext() async {
        let suite = "StarlightMacWindowCoordTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let identityStore = ClientIdentityStore(service: suite)
        defer {
            identityStore.deleteAll()
            defaults.removePersistentDomain(forName: suite)
        }
        let model = AppModel(settingsStore: SettingsStore(defaults: defaults), identityStore: identityStore)
        let host = Host(name: "Desk PC", address: "192.0.2.10", isPaired: true, state: .online)
        let app = StreamApp(id: 101, title: "Steam")
        let first = ActiveStreamContext(host: host, app: app, isResume: false)
        model.activeStream = first

        let coordinator = MacStreamWindowCoordinator()
        var dismissed = 0
        coordinator.beginStream(
            first,
            openInNewWindow: true,
            openStreamWindow: {},
            dismissStreamWindow: { dismissed += 1 }
        )

        var disconnectCalls = 0
        var quitCalls = 0
        coordinator.registerSession(
            streamID: first.id,
            onPrepareForTermination: {},
            onDisconnectAndWait: { disconnectCalls += 1 },
            onQuitAndDisconnect: {
                quitCalls += 1
                return nil
            }
        )

        await coordinator.endActiveStreamForReplacement(quitApp: false, model: model)
        XCTAssertEqual(disconnectCalls, 1)
        XCTAssertEqual(quitCalls, 0)
        XCTAssertNil(model.activeStream)
        XCTAssertTrue(coordinator.isSwitchingStream)
        // Window stays open while replacement starts so it does not flash closed.
        XCTAssertEqual(dismissed, 0)

        // Aborted replacement dismisses the separate stream window cleanly.
        coordinator.finishReplacement(startedNewStream: false) { dismissed += 1 }
        XCTAssertFalse(coordinator.isSwitchingStream)
        XCTAssertNil(coordinator.presentation)
        XCTAssertEqual(dismissed, 1)
    }

    @MainActor
    func testStreamWindowResizeAndCloseNotification() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false

        window.resizeStreamContent(to: CGSize(width: 960, height: 540), centerOnScreen: false)
        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).size.width, 960, accuracy: 1)
        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).size.height, 540, accuracy: 1)

        let adapter = MacStreamWindowAdapter.AdapterView(frame: .zero)
        var closeCount = 0
        adapter.onWindowWillClose = { closeCount += 1 }
        window.contentView?.addSubview(adapter)

        window.close()
        XCTAssertEqual(closeCount, 1)
        adapter.restoreWindow()
    }
}
