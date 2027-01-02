import AppKit
import StarlightCore
import SwiftUI

struct MacStreamView: View {
    let context: ActiveStreamContext
    @Bindable var model: AppModel
    @Bindable var streamCommands: MacStreamCommandBridge
    let displayCapabilities: MacDisplayCapabilities
    var windowCoordinator: MacStreamWindowCoordinator? = nil
    var managesWindowTitle = false
    let onClose: () -> Void

    @Environment(\.displayScale) private var displayScale
    @State private var session: MoonlightSession?
    @State private var showStatsOverlay: Bool
    @State private var isFullScreen = false
    @State private var hasStarted = false
    @State private var leaving = false
    @State private var hostWindow: NSWindow?
    @State private var activityGuard = MacStreamActivityGuard()
    @State private var captureController = MacInputCaptureController()
    @State private var notice: String?
    @State private var rail = MacRailVisibility()
    @State private var captureNoticeTask: Task<Void, Never>?

    init(
        context: ActiveStreamContext,
        model: AppModel,
        streamCommands: MacStreamCommandBridge,
        displayCapabilities: MacDisplayCapabilities = .default,
        windowCoordinator: MacStreamWindowCoordinator? = nil,
        managesWindowTitle: Bool = false,
        onClose: @escaping () -> Void
    ) {
        self.context = context
        self.model = model
        self.streamCommands = streamCommands
        self.displayCapabilities = displayCapabilities
        self.windowCoordinator = windowCoordinator
        self.managesWindowTitle = managesWindowTitle
        self.onClose = onClose
        _showStatsOverlay = State(initialValue: model.settings.showStatsOverlay)
    }

    private func disconnect(_ active: MoonlightSession) {
        guard !leaving else { return }
        leaving = true
        captureNoticeTask?.cancel()
        captureController.releaseCapture()
        captureController.isStreamActive = false
        activityGuard.end()
        streamCommands.reset()
        windowCoordinator?.unregisterSession(streamID: context.id)
        active.disconnect()
        if !model.demoMode, !(windowCoordinator?.isTerminating ?? false) {
            let hostID = context.host.id
            Task { await model.refreshHost(hostID) }
        }
        onClose()
    }

    private func quitAndDisconnect(_ active: MoonlightSession) {
        guard !leaving else { return }
        leaving = true
        captureNoticeTask?.cancel()
        captureController.releaseCapture()
        captureController.isStreamActive = false
        activityGuard.end()
        streamCommands.reset()
        windowCoordinator?.unregisterSession(streamID: context.id)
        Task {
            let err = await active.quitAppAndDisconnect()
            if let err {
                model.bannerError = err
            }
            if model.demoMode { model.markRunning(hostID: context.host.id, appID: 0) }
            await model.refreshHost(context.host.id)
            onClose()
        }
    }

    private func quitRunningAndClose(_ active: MoonlightSession) {
        guard !leaving else { return }
        leaving = true
        captureNoticeTask?.cancel()
        captureController.releaseCapture()
        captureController.isStreamActive = false
        activityGuard.end()
        streamCommands.reset()
        windowCoordinator?.unregisterSession(streamID: context.id)
        active.disconnect()
        Task {
            await model.quitRunningApp(on: context.host)
            await model.refreshHost(context.host.id)
            onClose()
        }
    }

    private var blockedByRunningTitle: String? {
        guard case .ended(let error)? = session?.state else { return nil }
        let host = model.hosts.first(where: { $0.id == context.host.id })
        guard MacRunningSessionPolicy.isBlockedByRunningSession(error: error, host: host),
              let host else { return nil }
        return MacRunningSessionPolicy.runningTitle(host: host, apps: model.appsByHostID[host.id] ?? []) ?? "another app"
    }

    private func restartAt(_ plan: StreamRestartPlan, session active: MoonlightSession) {
        captureNoticeTask?.cancel()
        captureController.releaseCapture()
        model.recordStreamScene(plan.sizes.metrics)
        active.restart(
            settings: plan.settings,
            nativeSize: plan.sizes.nativeForStream,
            safeAreaSize: plan.sizes.safePixelSize
        )
    }

    private func toggleCapture() {
        if !captureController.isCaptured {
            hostWindow?.makeKeyAndOrderFront(nil)
        }
        let warpPoint: CGPoint? = hostWindow.map { window in
            let mainHeight = CGDisplayBounds(CGMainDisplayID()).height
            return CGPoint(x: window.frame.midX, y: mainHeight - window.frame.midY)
        }
        captureController.toggleCapture(warpTo: warpPoint)
    }

    private func grabInput() {
        guard !captureController.isCaptured else { return }
        toggleCapture()
    }

    private func toggleFullScreen() {
        hostWindow?.makeKeyAndOrderFront(nil)
        hostWindow?.toggleFullScreen(nil)
    }

    private func handleShortcut(_ shortcut: MacStreamShortcut, session active: MoonlightSession) {
        switch shortcut {
        case .disconnect: disconnect(active)
        case .disconnectAndQuit: NSApp.terminate(nil)
        case .toggleCapture: toggleCapture()
        case .toggleFullScreen: toggleFullScreen()
        case .toggleStats: showStatsOverlay.toggle()
        case .toggleMouseMode: captureController.toggleMouseMode()
        case .toggleCursor: captureController.togglePointerHidden()
        case .togglePointerLock: captureController.togglePointerLock()
        case .toggleSystemKeys: captureController.toggleCommandShortcuts()
        case .typeClipboard: captureController.typeText(NSPasteboard.general.string(forType: .string))
        case .minimize:
            // A full screen window cannot be minimized.
            if isFullScreen { NSApp.hide(nil) } else { hostWindow?.miniaturize(nil) }
        }
    }

    private func showNotice(_ text: String) {
        captureNoticeTask?.cancel()
        notice = text
        captureNoticeTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(2500))
            guard !Task.isCancelled else { return }
            notice = nil
        }
    }

    private func videoAspect(_ active: MoonlightSession) -> CGFloat {
        if model.demoStream { return model.demoVideoAspect }
        let width = active.stats.width
        let height = active.stats.height
        return width > 0 && height > 0 ? CGFloat(width) / CGFloat(height) : 16.0 / 9.0
    }

    private func activeWindowMetrics(proxy: GeometryProxy) -> (metrics: StreamSceneMetrics, videoTopInset: CGFloat) {
        let activeFullScreen = isFullScreen || displayCapabilities.isFullScreen
        let titleBarHeight = activeFullScreen ? 0 : proxy.safeAreaInsets.top
        let fullSize = CGSize(
            width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
            height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom - titleBarHeight
        )
        let activeFrame = (hostWindow?.starlightContentFrameInScreen ?? displayCapabilities.windowContentFrameInScreen)?
            .belowTitleBar(titleBarHeight)
        let metrics = displayCapabilities.safeArea.sceneMetrics(
            windowContentSize: fullSize,
            windowFrameInScreen: activeFrame,
            isFullScreen: activeFullScreen,
            scale: displayScale
        )
        let windowInsets = displayCapabilities.safeArea.windowSafeAreaInsets(
            windowContentSize: activeFrame?.size ?? fullSize,
            windowFrameInScreen: activeFrame,
            isFullScreen: activeFullScreen
        )
        let topInset = MacStreamSafeAreaLayout.topInset(
            shape: model.settings.shape,
            isFullScreen: activeFullScreen,
            windowSafeAreaInsets: windowInsets,
            titleBarHeight: titleBarHeight
        )
        return (metrics, topInset)
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = activeWindowMetrics(proxy: proxy)
            ZStack {
                Color.black
                    .ignoresSafeArea()

                if let active = session {
                    let restartPlan: StreamRestartPlan? = active.state == .streaming
                        ? model.restartPlan(
                            metrics: layout.metrics,
                            streamWidth: active.stats.width,
                            streamHeight: active.stats.height
                        )
                        : nil

                    ZStack {
                        MacVideoDisplayView(scalingMode: model.settings.videoScaling) { layer in
                            active.attach(displayLayer: layer)
                        }

                        if model.demoStream {
                            GeometryReader { videoProxy in
                                let drawn = MacStreamVideoFrame.drawnRect(
                                    in: videoProxy.size,
                                    videoAspect: videoAspect(active),
                                    scalingMode: model.settings.videoScaling
                                )
                                MacDemoVideoCard(frame: model.demoStreamFrame)
                                    .frame(width: drawn.width, height: drawn.height)
                                    .position(x: drawn.midX, y: drawn.midY)
                                    .allowsHitTesting(false)
                            }
                            .clipped()
                        }

                        MacStreamCaptureView(
                            controller: captureController,
                            videoSize: CGSize(
                                width: max(active.stats.width, 0),
                                height: max(active.stats.height, 0)
                            ),
                            scalingMode: model.settings.videoScaling,
                            onShortcut: { handleShortcut($0, session: active) },
                            onGrab: grabInput
                        )
                    }
                    .padding(.top, layout.videoTopInset)
                    .ignoresSafeArea()

                    MacStreamHUDView(
                        session: active,
                        showStatsOverlay: showStatsOverlay,
                        isFullScreen: isFullScreen,
                        isCaptured: captureController.isCaptured,
                        notice: notice,
                        rail: rail,
                        onToggleCapture: toggleCapture,
                        onToggleFullScreen: toggleFullScreen,
                        onToggleStats: {
                            showStatsOverlay.toggle()
                        },
                        onSendSpecialKey: { shortcut in
                            shortcut.send()
                        },
                        onRestartAtCurrentSize: restartPlan.map { plan in
                            { restartAt(plan, session: active) }
                        },
                        onDisconnect: {
                            disconnect(active)
                        },
                        onQuitAndDisconnect: {
                            quitAndDisconnect(active)
                        },
                        hostName: context.host.name,
                        blockedByRunningTitle: blockedByRunningTitle,
                        onQuitRunningAndClose: {
                            quitRunningAndClose(active)
                        }
                    )
                    .padding(.top, max(0, layout.videoTopInset - proxy.safeAreaInsets.top))
                    .onChange(of: restartPlan, initial: true) { _, plan in
                        streamCommands.onRestartAtCurrentSize = plan.map { plan in
                            { restartAt(plan, session: active) }
                        }
                    }
                }
            }
            .background(
                MacStreamWindowAdapter(
                    onWindowReady: { window in
                        hostWindow = window
                        if managesWindowTitle {
                            window.title = "\(context.app.title) · \(context.host.name)"
                        }
                    },
                    onFullScreenChanged: { fullScreen in
                        isFullScreen = fullScreen
                    },
                    onWindowWillClose: {
                        if let active = session {
                            disconnect(active)
                        } else if !leaving {
                            leaving = true
                            streamCommands.reset()
                            windowCoordinator?.unregisterSession(streamID: context.id)
                            onClose()
                        }
                    }
                )
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
            )
            .onAppear {
                activityGuard.begin()
                let activeSession: MoonlightSession
                if let existing = session {
                    activeSession = existing
                } else {
                    let created = MoonlightSession(httpClient: model.httpClient)
                    session = created
                    activeSession = created
                }

                wireCommands(for: activeSession)
                windowCoordinator?.registerSession(
                    streamID: context.id,
                    onPrepareForTermination: {
                        leaving = true
                        captureNoticeTask?.cancel()
                        captureController.releaseCapture()
                        captureController.isStreamActive = false
                        activityGuard.end()
                        streamCommands.reset()
                    },
                    onDisconnectAndWait: {
                        leaving = true
                        captureNoticeTask?.cancel()
                        captureController.releaseCapture()
                        captureController.isStreamActive = false
                        activityGuard.end()
                        streamCommands.reset()
                        await activeSession.disconnectAndWait()
                    },
                    onQuitAndDisconnect: {
                        leaving = true
                        captureNoticeTask?.cancel()
                        captureController.releaseCapture()
                        captureController.isStreamActive = false
                        activityGuard.end()
                        streamCommands.reset()
                        if model.demoMode { model.markRunning(hostID: context.host.id, appID: 0) }
                        return await activeSession.quitAppAndDisconnect()
                    }
                )

                if model.demoStream {
                    hasStarted = true
                    activeSession.enterDemoStreaming(
                        width: Int(model.demoStreamPixels.width),
                        height: Int(model.demoStreamPixels.height)
                    )
                    captureController.isStreamActive = true
                }

                if !hasStarted {
                    hasStarted = true
                    let metrics = activeWindowMetrics(proxy: proxy).metrics
                    let sizes = model.streamSizes(for: metrics)
                    model.recordStreamScene(metrics)
                    let supportsHDR: Bool
                    if let screen = hostWindow?.screen {
                        supportsHDR = MacDisplayCapabilities.from(screen: screen).supportsHDR
                    } else if displayCapabilities.safeArea.screenFrame.width > 0 {
                        supportsHDR = displayCapabilities.supportsHDR
                    } else {
                        supportsHDR = model.displaySupportsHDR
                    }
                    activeSession.start(
                        host: context.host,
                        app: context.app,
                        settings: model.settingsForStream(nativePixels: sizes.pixelSize),
                        nativeSize: sizes.nativeForStream,
                        safeAreaSize: sizes.safePixelSize,
                        displaySupportsHDR: supportsHDR,
                        isResume: context.isResume
                    )
                }
            }
            .onChange(of: showStatsOverlay) { _, shown in
                streamCommands.showStatsOverlay = shown
            }
            .onChange(of: captureController.isCaptured) { _, captured in
                streamCommands.isCaptured = captured
                if captured {
                    showNotice("Mouse and keyboard captured · Ctrl+Option+Shift to release")
                } else {
                    captureNoticeTask?.cancel()
                    notice = nil
                    rail.revealBriefly()
                }
            }
            .onChange(of: model.settings.railMode, initial: true) { _, mode in
                rail.setMode(mode)
            }
            .onChange(of: session?.state) { _, newState in
                captureController.isStreamActive = (newState == .streaming)
                if newState == .streaming {
                    rail.revealBriefly()
                    // Only when this window is in front, so a stream never takes the mouse from another app.
                    if !model.demoStream, NSApp.isActive, hostWindow?.isKeyWindow == true { grabInput() }
                }
                if case .ended(let error?) = newState, error != .cancelled {
                    // tells the error card whether the host still holds a session
                    Task { await model.refreshHost(context.host.id) }
                }
                if case .ended(nil) = newState {
                    guard !leaving else { return }
                    leaving = true
                    captureNoticeTask?.cancel()
                    captureController.releaseCapture()
                    activityGuard.end()
                    streamCommands.reset()
                    windowCoordinator?.unregisterSession(streamID: context.id)
                    onClose()
                }
            }
            .onDisappear {
                captureNoticeTask?.cancel()
                captureController.releaseCapture()
                captureController.isStreamActive = false
                activityGuard.end()
                if !leaving {
                    leaving = true
                    streamCommands.reset()
                    windowCoordinator?.unregisterSession(streamID: context.id)
                    if let active = session, active.state != .idle {
                        active.disconnect()
                    }
                    onClose()
                }
            }
        }
    }

    private func wireCommands(for active: MoonlightSession) {
        captureController.onNotice = { showNotice($0) }
        streamCommands.isStreaming = true
        streamCommands.isCaptured = captureController.isCaptured
        streamCommands.showStatsOverlay = showStatsOverlay
        streamCommands.onToggleCapture = {
            toggleCapture()
        }
        streamCommands.onToggleFullScreen = {
            toggleFullScreen()
        }
        streamCommands.onToggleStats = {
            showStatsOverlay.toggle()
        }
        streamCommands.onSendSpecialKey = { shortcut in
            shortcut.send()
        }
        streamCommands.onDisconnect = {
            disconnect(active)
        }
        streamCommands.onQuitAndDisconnect = {
            quitAndDisconnect(active)
        }
    }
}

private struct MacStreamHUDView: View {
    let session: MoonlightSession
    let showStatsOverlay: Bool
    let isFullScreen: Bool
    let isCaptured: Bool
    let notice: String?
    let rail: MacRailVisibility
    let onToggleCapture: () -> Void
    let onToggleFullScreen: () -> Void
    let onToggleStats: () -> Void
    let onSendSpecialKey: (SpecialKeyShortcut) -> Void
    var onRestartAtCurrentSize: (() -> Void)?
    let onDisconnect: () -> Void
    let onQuitAndDisconnect: () -> Void
    var hostName: String = ""
    var blockedByRunningTitle: String?
    var onQuitRunningAndClose: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            VStack(spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        if showStatsOverlay && session.state == .streaming {
                            statsPill
                        }
                        if let notice = session.audioState.noticeMessage, session.state == .streaming {
                            warningPill(notice, symbol: "speaker.slash.fill", tint: .orange)
                        }
                        if session.stats.isSlowConnection && session.state == .streaming {
                            warningPill("Slow connection to PC, reduce your bitrate", symbol: "exclamationmark.triangle.fill", tint: .yellow)
                        } else if session.isConnectionPoor && session.state == .streaming {
                            warningPill("Poor network connection", symbol: "wifi.exclamationmark", tint: .yellow)
                        }
                    }

                    Spacer(minLength: 0)

                    if session.state == .streaming && !isCaptured {
                        ZStack(alignment: .topTrailing) {
                            Color.clear
                                .frame(width: 230, height: 44)
                                .allowsHitTesting(false)
                            if rail.isShown {
                                controlsBar
                                    .fixedSize()
                                    .transition(.opacity)
                            }
                        }
                        .background(MacHoverZone { rail.setHovering($0) }.padding(-16))
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: rail.isShown)
                        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in
                            rail.menuDidOpen()
                        }
                        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in
                            rail.menuDidClose()
                        }
                        .onDisappear { rail.setHovering(false) }
                    }
                }

                Spacer(minLength: 0)

                if session.state == .streaming, let notice {
                    captureHintPill(notice)
                }
            }
            .padding(16)

            statusCard
        }
    }

    private func captureHintPill(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            .allowsHitTesting(false)
    }

    private var controlsBar: some View {
        HStack(spacing: 6) {
            Button(action: onToggleCapture) {
                Image(systemName: "computermouse")
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help("Capture Mouse & Keyboard")

            Button(action: onToggleStats) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .foregroundStyle(showStatsOverlay ? Color.accentColor : .primary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help(showStatsOverlay ? "Hide Performance Stats" : "Show Performance Stats")

            Button(action: onToggleFullScreen) {
                Image(systemName: isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help(isFullScreen ? "Exit Full Screen" : "Enter Full Screen")

            Menu {
                Button(SpecialKeyShortcut.escape.title) { onSendSpecialKey(.escape) }
                Button(SpecialKeyShortcut.windows.title) { onSendSpecialKey(.windows) }
                Button(SpecialKeyShortcut.altTab.title) { onSendSpecialKey(.altTab) }
                Button(SpecialKeyShortcut.ctrlAltDelete.title) { onSendSpecialKey(.ctrlAltDelete) }
                Menu("Function Keys") {
                    ForEach(1...12, id: \.self) { index in
                        Button("F\(index)") { onSendSpecialKey(.functionKey(index)) }
                    }
                }
            } label: {
                Image(systemName: "command")
                    .frame(width: 28, height: 28)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Special Keys")

            Menu {
                if let onRestartAtCurrentSize {
                    Button("Restart at This Size", systemImage: "arrow.clockwise", action: onRestartAtCurrentSize)
                }
                Button("Disconnect", action: onDisconnect)
                Button("Quit App on PC", role: .destructive, action: onQuitAndDisconnect)
            } label: {
                Image(systemName: "xmark.circle")
                    .foregroundStyle(.red)
                    .frame(width: 28, height: 28)
            } primaryAction: {
                onDisconnect()
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Disconnect or Quit App")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
    }

    private var statsPill: some View {
        let stats = session.stats
        let resText = stats.width > 0 ? "\(stats.width)×\(stats.height)" : "-"
        let codecText = stats.codecName.isEmpty ? "Video" : stats.codecName
        let fpsText = stats.renderedFPS > 0 ? String(format: "%.0f fps", stats.renderedFPS) : "- fps"
        let decodeText = stats.decodeLatencyMs > 0 ? String(format: "%.1f ms", stats.decodeLatencyMs) : "- ms"
        let rttText = stats.networkRTTMs > 0 ? "\(stats.networkRTTMs) ms RTT" : "-"
        let idrText = "\(stats.idrRequests) IDR"
        let dropText = stats.droppedFrames > 0 ? String(format: " · %d dropped (%.1f%%)", stats.droppedFrames, stats.droppedPercent) : ""

        return HStack(spacing: 8) {
            Text("\(resText) · \(codecText) · \(fpsText) · decode \(decodeText) · \(rttText) · \(idrText)\(dropText)")
                .font(.caption.monospacedDigit())
            if stats.isHDRActive {
                Text("HDR")
                    .font(.caption2.bold())
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.25), in: Capsule())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
    }

    private func warningPill(_ message: String, symbol: String, tint: Color) -> some View {
        Label(message, systemImage: symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.3), lineWidth: 1))
    }

    @ViewBuilder
    private var statusCard: some View {
        switch session.state {
        case .connecting(let stage):
            VStack(spacing: 14) {
                ProgressView()
                Text(stage)
                    .font(.headline)
                Button("Cancel", action: onDisconnect)
                    .buttonStyle(.bordered)
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        case .reconnecting:
            VStack(spacing: 14) {
                ProgressView()
                Text("Reconnecting...")
                    .font(.headline)
                Button("Disconnect", action: onDisconnect)
                    .buttonStyle(.bordered)
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        case .ended where blockedByRunningTitle != nil:
            VStack(spacing: 14) {
                Image(systemName: "play.circle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.orange)
                Text("Session Still Running")
                    .font(.headline)
                Text("\(hostName) still has \(blockedByRunningTitle ?? "another app") running from an earlier stream and won't start a new one until it's quit.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    Button("Close", action: onDisconnect)
                        .buttonStyle(.bordered)
                    Button("Quit \(blockedByRunningTitle ?? "It")", role: .destructive, action: onQuitRunningAndClose)
                        .buttonStyle(.borderedProminent)
                }
            }
            .frame(maxWidth: 380)
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        case .ended(let error):
            VStack(spacing: 12) {
                Image(systemName: error == nil ? "checkmark.circle" : "exclamationmark.triangle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(error == nil ? Color.accentColor : .orange)
                Text(error?.title ?? "Stream Ended")
                    .font(.headline)
                if let error {
                    Text(error.summaryMessage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if let firewallHint = error.portFirewallHint(isRemoteOrTunnel: session.isRemoteOrTunnel) {
                        VStack(spacing: 4) {
                            Text(error.blockedPorts.formattedList)
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.center)
                            Text(firewallHint)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                }
                Button("Close", action: onDisconnect)
                    .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: 380)
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        case .idle, .streaming, .pausedForResume:
            EmptyView()
        }
    }
}

private struct MacDemoVideoCard: View {
    var frame: CGImage?

    var body: some View {
        if let frame {
            Image(decorative: frame, scale: 1)
                .resizable()
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.44, green: 0.43, blue: 0.96),
                    Color(red: 0.25, green: 0.67, blue: 0.95),
                    Color(red: 0.16, green: 0.85, blue: 0.92)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: 8) {
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(.white)
                Text("game video")
                    .font(.headline)
                    .foregroundStyle(.white)
            }
        }
    }
}
