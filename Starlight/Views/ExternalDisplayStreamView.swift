import SwiftUI

struct ExternalStreamDisplayView: View {
    let context: ActiveStreamContext
    let session: MoonlightSession
    @Bindable var model: AppModel

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            VideoDisplayView(scalingMode: model.settings.videoScaling) { layer in
                session.attach(displayLayer: layer)
            }
            .ignoresSafeArea()

            #if DEBUG
            if model.demoStream {
                StreamDemoVideoCard(
                    scalingMode: model.settings.videoScaling,
                    aspect: model.demoVideoAspect,
                    frame: model.demoStreamFrame
                )
                .ignoresSafeArea()
            }
            #endif

            VStack(alignment: .leading, spacing: 8) {
                if model.settings.showStatsOverlay && session.state == .streaming {
                    let lines = session.stats.overlayLines
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(24)

            statusBadge
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .background(
            ExternalDisplayMetricsObserver { descriptor in
                model.handleExternalDisplayMetrics(descriptor, for: context)
            }
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
        )
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            session.handleDidEnterBackground()
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch session.state {
        case .connecting(let stage):
            VStack(spacing: 12) {
                ProgressView()
                    .tint(.white)
                Text(stage)
                    .font(.headline)
                    .foregroundStyle(.white)
            }
            .padding(20)
            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 16))
        case .reconnecting:
            VStack(spacing: 12) {
                ProgressView()
                    .tint(.white)
                Text("Resuming \(context.app.title)…")
                    .font(.headline)
                    .foregroundStyle(.white)
            }
            .padding(20)
            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 16))
        case .pausedForResume:
            VStack(spacing: 8) {
                Image(systemName: "pause.circle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.white)
                Text("Stream Paused")
                    .font(.headline)
                    .foregroundStyle(.white)
            }
            .padding(20)
            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 16))
        default:
            EmptyView()
        }
    }
}

struct ExternalDisplayStreamPanel: View {
    let context: ActiveStreamContext
    let session: MoonlightSession
    @Bindable var model: AppModel
    let windowID: UUID

    @State private var showTrackpad = false
    @State private var showSoftwareKeyboard = false

    private var statusLine: String {
        switch session.state {
        case .idle:
            return context.host.name
        case .connecting(let stage):
            return "\(context.host.name) · \(stage)"
        case .reconnecting:
            return "\(context.host.name) · Reconnecting…"
        case .pausedForResume:
            return "\(context.host.name) · Paused"
        case .streaming:
            var parts = [context.host.name]
            if session.stats.width > 0 && session.stats.height > 0 {
                parts.append("\(session.stats.width)×\(session.stats.height)")
            }
            if !session.isInputCaptured {
                parts.append("Input released")
            }
            return parts.joined(separator: " · ")
        case .ended(let error):
            guard let error else { return context.host.name }
            if !error.blockedPorts.isEmpty {
                return "\(error.summaryMessage) (\(error.blockedPorts.formattedList))"
            }
            return error.summaryMessage
        }
    }

    private var blockedByRunningTitle: String? {
        guard case .ended(let error) = session.state else { return nil }
        let host = model.hosts.first(where: { $0.id == context.host.id })
        guard RunningSessionPolicy.isBlockedByRunningSession(error: error, host: host), let host else { return nil }
        return RunningSessionPolicy.runningTitle(host: host, apps: model.appsByHostID[host.id] ?? []) ?? "another app"
    }

    var body: some View {
        VStack(spacing: 10) {
            if showTrackpad && session.state == .streaming {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color(.tertiarySystemGroupedBackground))
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color(.separator), lineWidth: 0.5)
                    Text("Trackpad · drag to move, tap to click, two fingers to scroll")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                    TouchMouseInputView(
                        isEnabled: session.state == .streaming,
                        touchMode: .trackpad,
                        scalingMode: model.settings.videoScaling,
                        videoSize: CGSize(
                            width: max(session.stats.width, 0),
                            height: max(session.stats.height, 0)
                        ),
                        tracksPointer: false,
                        onEdgeSwipeDisconnect: {}
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .frame(height: 140)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    infoBlock
                    Spacer(minLength: 8)
                    actionButtons
                }
                VStack(alignment: .leading, spacing: 10) {
                    infoBlock
                    actionButtons
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(Color(.separator), lineWidth: 0.5)
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .background(
            SoftwareKeyboardBridge(isPresented: $showSoftwareKeyboard)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        )
        .onChange(of: session.state) { _, newState in
            if case .ended(let error?) = newState, error != .cancelled {
                Task { await model.refreshHost(context.host.id) }
            }
            if case .ended(nil) = newState {
                model.clearEndedStream(id: context.id)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("external-display-panel")
    }

    private var infoBlock: some View {
        HStack(spacing: 10) {
            Image(systemName: "display")
                .font(.title2)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Streaming \(context.app.title) on Display")
                    .font(.headline)
                    .lineLimit(1)
                Text(statusLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }

    private var actionButtons: some View {
        HStack(spacing: 8) {
            if session.state == .pausedForResume {
                Button {
                    session.resumeAfterBackground()
                } label: {
                    Label("Resume", systemImage: "play.fill")
                        .lineLimit(1)
                }
                .buttonStyle(.borderedProminent)
                .frame(minHeight: 44)
            } else if session.state == .streaming {
                Button {
                    showTrackpad.toggle()
                } label: {
                    Image(systemName: "rectangle.and.hand.point.up.left")
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.bordered)
                .tint(showTrackpad ? .accentColor : nil)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel(showTrackpad ? "Hide Trackpad" : "Show Trackpad")

                Button {
                    showSoftwareKeyboard.toggle()
                } label: {
                    Image(systemName: "keyboard")
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.bordered)
                .tint(showSoftwareKeyboard ? .accentColor : nil)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel(showSoftwareKeyboard ? "Hide Keyboard" : "Show Keyboard")

                Button {
                    session.setInputCaptured(!session.isInputCaptured)
                } label: {
                    Image(systemName: session.isInputCaptured ? "cursorarrow.motionlines" : "cursorarrow")
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.bordered)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel(session.isInputCaptured ? "Release Keyboard and Pointer" : "Capture Keyboard and Pointer")

                Menu {
                    Button {
                        model.moveStreamToWindow(windowID)
                    } label: {
                        Label("Move Stream to iPad", systemImage: "ipad")
                    }
                    Button(role: .destructive) {
                        Task {
                            let err = await session.quitAppAndDisconnect()
                            if let err { model.bannerError = err }
                            if model.demoMode { model.markRunning(hostID: context.host.id, appID: 0) }
                            await model.refreshHost(context.host.id)
                            model.clearEndedStream(id: context.id)
                        }
                    } label: {
                        Label("Quit App on PC", systemImage: "xmark.circle")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.bordered)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel("More")
            } else if let runningTitle = blockedByRunningTitle {
                Button("Quit \(runningTitle)", role: .destructive) {
                    Task {
                        session.disconnect()
                        await model.quitRunningApp(on: context.host)
                        await model.refreshHost(context.host.id)
                        model.clearEndedStream(id: context.id)
                    }
                }
                .lineLimit(1)
                .buttonStyle(.borderedProminent)
                .frame(minHeight: 44)
            }

            Button(role: .destructive) {
                model.endActiveStream()
            } label: {
                Label("Disconnect", systemImage: "xmark")
                    .lineLimit(1)
            }
            .buttonStyle(.borderedProminent)
            .frame(minHeight: 44)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}
