import StarlightCore
import SwiftUI
import UIKit

struct TVStreamView: View {
    let context: ActiveStreamContext
    @Bindable var model: AppModel
    let onClose: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var session: MoonlightSession?
    @State private var showMenu = false
    @State private var showStatsOverlay: Bool
    @State private var hasStarted = false
    @State private var isLeaving = false
    @FocusState private var streamSurfaceFocused: Bool
    @FocusState private var focusedMenuItem: TVStreamMenuItem?

    init(context: ActiveStreamContext, model: AppModel, onClose: @escaping () -> Void) {
        self.context = context
        self.model = model
        self.onClose = onClose
        _showStatsOverlay = State(initialValue: model.settings.showStatsOverlay)
    }

    private var effectiveState: StreamLifecycleState {
        session?.state ?? .connecting(stage: "Starting \(context.app.title)...")
    }

    private var controllerInteractionEnabled: Bool {
        TVStreamRemotePolicy.shouldAllowControllerUserInteraction(
            isMenuPresented: showMenu,
            state: effectiveState,
            connectedControllerCount: session?.connectedControllerCount ?? 0
        )
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let session {
                TVVideoLayerView(
                    scalingMode: model.settings.videoScaling,
                    controllerUserInteractionEnabled: controllerInteractionEnabled,
                    onLayerReady: { layer in
                        session.attach(displayLayer: layer)
                    },
                    onMenuPressed: {
                        handleMenuPress()
                    }
                )
                .ignoresSafeArea()
            }

            if model.demoMode || model.demoStream {
                demoStreamSurface
                    .ignoresSafeArea()
            }

            if !showMenu, case .streaming = effectiveState {
                Color.clear
                    .contentShape(Rectangle())
                    .focusable(true)
                    .focused($streamSurfaceFocused)
                    .onExitCommand {
                        handleMenuPress()
                    }
                    .accessibilityLabel("Active stream \(context.app.title)")
                    .accessibilityIdentifier("tv-stream-surface")
            }

            if showStatsOverlay, case .streaming = effectiveState {
                statsOverlay
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 64)
                    .padding(.vertical, 48)
                    .allowsHitTesting(false)
            }

            if let session, session.audioState.isDegraded, case .streaming = session.state {
                audioDegradedBanner(reason: session.audioState.noticeMessage ?? "Audio unavailable. Streaming muted.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 54)
                    .allowsHitTesting(false)
            }

            statusOrErrorOverlay

            if showMenu {
                streamMenuOverlay
                    .transition(.opacity)
            }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            startIfNeeded()
            streamSurfaceFocused = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            if !isLeaving {
                session?.disconnect()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard !model.demoMode, !model.demoStream else { return }
            if phase == .background {
                session?.handleDidEnterBackground()
            }
        }
        .onChange(of: showMenu) { _, presented in
            if presented {
                focusedMenuItem = .resume
            } else {
                focusedMenuItem = nil
                streamSurfaceFocused = true
            }
        }
        .onExitCommand {
            handleMenuPress()
        }
    }

    private var demoStreamSurface: some View {
        let dims = TVSettingsPolicy.dimensions(for: model.settings, nativeSize: model.scenePixelSize)
        return ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.07, green: 0.11, blue: 0.22),
                    Color(red: 0.04, green: 0.05, blue: 0.10)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: 18) {
                Image(systemName: "play.tv.fill")
                    .font(.system(size: 72))
                    .foregroundStyle(.white.opacity(0.85))
                Text(context.app.title)
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(.white)
                Text("\(context.host.name) · \(String(dims.width))x\(String(dims.height)) @ \(model.settings.fps.rawValue) fps")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.7))
                Text("Press Menu on the remote for stream controls")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.top, 8)
            }
        }
    }

    private var statsOverlay: some View {
        let lines: [String]
        if model.demoMode || model.demoStream {
            let dims = TVSettingsPolicy.dimensions(for: model.settings, nativeSize: model.scenePixelSize)
            lines = [
                "\(dims.width)x\(dims.height) · HEVC · \(model.settings.fps.rawValue) fps",
                "Decode 1.4 ms · RTT 2 ms · 0 IDR"
            ]
        } else if let stats = session?.stats {
            let dims = stats.width > 0 && stats.height > 0 ? "\(stats.width)x\(stats.height)" : "Waiting"
            let codec = stats.codecName.isEmpty ? "Video" : stats.codecName
            let hdr = stats.isHDRActive ? " HDR" : ""
            let fps = Int(stats.renderedFPS.rounded())
            lines = [
                "\(dims) · \(codec)\(hdr) · \(fps) fps",
                String(format: "Decode %.1f ms · RTT %d ms · %d IDR", stats.decodeLatencyMs, stats.networkRTTMs, stats.idrRequests)
            ]
        } else {
            lines = []
        }

        return VStack(alignment: .leading, spacing: 6) {
            ForEach(lines, id: \.self) { line in
                Text(line)
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("tv-stream-stats-overlay")
    }

    private func audioDegradedBanner(reason: String) -> some View {
        Label(reason, systemImage: "speaker.slash.fill")
            .font(.callout.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            .background(Color.orange.opacity(0.85), in: Capsule())
    }

    @ViewBuilder
    private var statusOrErrorOverlay: some View {
        switch effectiveState {
        case .connecting(let stage):
            VStack(spacing: 24) {
                ProgressView()
                Text(stage)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                Button("Cancel") {
                    disconnectAndClose()
                }
            }
            .padding(48)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28))

        case .reconnecting:
            VStack(spacing: 24) {
                ProgressView()
                Text("Reconnecting to \(context.host.name)...")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                Button("Disconnect") {
                    disconnectAndClose()
                }
            }
            .padding(48)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28))

        case .ended(let error):
            endedOverlay(error: error)

        case .idle, .streaming, .pausedForResume:
            EmptyView()
        }
    }

    @ViewBuilder
    private func endedOverlay(error: StreamError?) -> some View {
        let latestHost = model.hosts.first(where: { $0.id == context.host.id }) ?? context.host
        let blockedByRunning = RunningSessionPolicy.isBlockedByRunningSession(error: error, host: latestHost)
        let runningTitle = RunningSessionPolicy.runningTitle(
            host: latestHost,
            apps: model.appsByHostID[latestHost.id] ?? []
        ) ?? "the running app"

        VStack(spacing: 24) {
            if blockedByRunning {
                Text("Session Still Running")
                    .font(.title2.weight(.bold))
                Text("\(latestHost.name) is still running \(runningTitle). Quit it on the PC to start \(context.app.title).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 760)
                HStack(spacing: 24) {
                    Button("Quit \(runningTitle) & Retry", role: .destructive) {
                        Task {
                            await model.quitRunningApp(on: latestHost)
                            await model.refreshHost(latestHost.id)
                            restartConnection()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Close") {
                        disconnectAndClose()
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                Text(error?.title ?? "Stream Ended")
                    .font(.title2.weight(.bold))
                Text(endedMessage(for: error))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 760)
                HStack(spacing: 24) {
                    if error != nil {
                        Button("Retry") {
                            restartConnection()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Button("Back to Apps") {
                        disconnectAndClose()
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(48)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28))
    }

    private func endedMessage(for error: StreamError?) -> String {
        guard let error else {
            return "Disconnected from \(context.host.name)."
        }
        if let portHint = error.portHint(isRemoteOrTunnel: session?.isRemoteOrTunnel ?? false) {
            return "\(error.summaryMessage)\n\n\(portHint)"
        }
        return error.localizedDescription
    }

    private var streamMenuOverlay: some View {
        ZStack {
            Color.black.opacity(0.62)
                .ignoresSafeArea()

            VStack(spacing: 22) {
                VStack(spacing: 6) {
                    Text(context.app.title)
                        .font(.title3.weight(.bold))
                        .lineLimit(1)
                    Text(context.host.name)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.bottom, 8)

                Button {
                    showMenu = false
                } label: {
                    Label("Resume Stream", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .focused($focusedMenuItem, equals: .resume)
                .accessibilityIdentifier("tv-stream-menu-resume")

                Button {
                    showStatsOverlay.toggle()
                } label: {
                    Label(
                        showStatsOverlay ? "Hide Performance Stats" : "Show Performance Stats",
                        systemImage: "chart.bar"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .focused($focusedMenuItem, equals: .toggleStats)
                .accessibilityIdentifier("tv-stream-menu-stats")

                Button {
                    disconnectAndClose()
                } label: {
                    Label("Disconnect", systemImage: "xmark")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .focused($focusedMenuItem, equals: .disconnect)
                .accessibilityIdentifier("tv-stream-menu-disconnect")

                Button(role: .destructive) {
                    quitAndClose()
                } label: {
                    Label("Quit App on PC", systemImage: "power")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .focused($focusedMenuItem, equals: .quitApp)
                .accessibilityIdentifier("tv-stream-menu-quit")
            }
            .padding(44)
            .frame(width: 560)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 32))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("tv-stream-menu")
        }
        .onExitCommand {
            handleMenuPress()
        }
    }

    private func handleMenuPress() {
        switch TVStreamRemotePolicy.actionForMenuPress(isMenuPresented: showMenu, state: effectiveState) {
        case .openMenu:
            showMenu = true
        case .closeMenu:
            showMenu = false
        case .dismissStream:
            disconnectAndClose()
        }
    }

    private func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true
        let newSession = MoonlightSession(httpClient: model.httpClient)
        session = newSession
        if model.demoMode || model.demoStream {
            #if DEBUG
            newSession.enterDemoStreaming()
            #endif
            return
        }
        startSession(newSession)
    }

    private func restartConnection() {
        guard let session else { return }
        if model.demoMode || model.demoStream {
            #if DEBUG
            session.enterDemoStreaming()
            #endif
            return
        }
        startSession(session)
    }

    private func startSession(_ session: MoonlightSession) {
        let nativeSize = model.scenePixelSize
        var resolvedSettings = model.settings
        resolvedSettings.resolution = TVSettingsPolicy.resolvedResolution(
            model.settings.resolution,
            nativeSize: nativeSize
        )
        resolvedSettings.shape = .widescreen
        session.start(
            host: context.host,
            app: context.app,
            settings: resolvedSettings,
            nativeSize: nativeSize,
            safeAreaSize: nativeSize,
            displaySupportsHDR: model.displaySupportsHDR,
            isResume: context.isResume
        )
    }

    private func disconnectAndClose() {
        guard !isLeaving else { return }
        isLeaving = true
        showMenu = false
        session?.disconnect()
        onClose()
    }

    private func quitAndClose() {
        guard !isLeaving else { return }
        isLeaving = true
        showMenu = false
        if model.demoMode || model.demoStream {
            model.markRunning(hostID: context.host.id, appID: 0)
            session?.disconnect()
            onClose()
            return
        }
        Task {
            if let err = await session?.quitAppAndDisconnect() {
                model.bannerError = err
            }
            await model.refreshHost(context.host.id)
            onClose()
        }
    }
}
