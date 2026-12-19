import SwiftUI

struct StreamOverlayView: View {
    let session: MoonlightSession
    @Binding var showStatsOverlay: Bool
    @Binding var scalingMode: VideoScalingMode
    @Binding var touchMode: TouchInputMode
    @Binding var showSoftwareKeyboard: Bool
    let onResumeAfterBackground: () -> Void
    let onDisconnect: () -> Void
    let onQuitAndDisconnect: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showStreamMenu = false

    var body: some View {
        GeometryReader { proxy in
            let reserved = ReservedRegionInsets.compute(from: proxy)
            let topPad = max(12, reserved.topExtra)
            let leadingPad = max(12, reserved.leadingExtra)
            let trailingPad = max(12, reserved.trailingExtra)
            let bottomPad = max(12, reserved.bottomExtra)

            ZStack {
                VStack(spacing: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        if showStatsOverlay && session.state == .streaming {
                            statsPill
                        }

                        Spacer(minLength: 8)

                        floatingControls
                    }

                    if let notice = session.audioState.noticeMessage, session.state == .streaming {
                        HStack {
                            audioMutedNotice(message: notice)
                            Spacer(minLength: 0)
                        }
                    }

                    if session.stats.isSlowConnection && session.state == .streaming {
                        HStack {
                            warningPill("Slow connection to PC — reduce your bitrate", symbol: "exclamationmark.triangle.fill")
                            Spacer(minLength: 0)
                        }
                    } else if session.isConnectionPoor && session.state == .streaming {
                        HStack {
                            warningPill("Poor network connection", symbol: "wifi.exclamationmark")
                            Spacer(minLength: 0)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .padding(.top, topPad)
                .padding(.leading, leadingPad)
                .padding(.trailing, trailingPad)
                .padding(.bottom, bottomPad)

                statusOverlayCard
                    .offset(y: foldCardOffsetY(reserved: reserved, height: proxy.size.height))
                    .padding(.horizontal, max(24, max(leadingPad, trailingPad)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .confirmationDialog(
            session.app?.title ?? "Stream",
            isPresented: $showStreamMenu,
            titleVisibility: .visible
        ) {
            Button(showSoftwareKeyboard ? "Hide Keyboard" : "Show Keyboard") {
                showSoftwareKeyboard.toggle()
            }

            Button(showStatsOverlay ? "Hide Performance Stats" : "Show Performance Stats") {
                if reduceMotion {
                    showStatsOverlay.toggle()
                } else {
                    withAnimation {
                        showStatsOverlay.toggle()
                    }
                }
            }

            Button("Video Scaling: \(scalingMode.title) → \(nextScalingMode.title)") {
                scalingMode = nextScalingMode
            }

            Button(touchMode == .trackpad ? "Switch to Direct Touch" : "Switch to Trackpad Mode") {
                touchMode = (touchMode == .trackpad) ? .direct : .trackpad
            }

            if session.audioState.isDegraded {
                Button("Retry Audio") {
                    session.retryAudio()
                }
            }

            Button("Disconnect") {
                onDisconnect()
            }

            Button("Quit App and Disconnect", role: .destructive) {
                onQuitAndDisconnect()
            }

            Button("Cancel", role: .cancel) {}
        } message: {
            if let host = session.host {
                Text("Connected to \(host.name). Swipe from the left edge or press L1+R1+Start+Select to disconnect while keeping the app running.")
            }
        }
    }

    private var nextScalingMode: VideoScalingMode {
        switch scalingMode {
        case .fill: return .fit
        case .fit: return .stretch
        case .stretch: return .fill
        }
    }

    private var floatingControls: some View {
        GlassEffectContainer(spacing: 12) {
            Button {
                showStreamMenu = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .modifier(GlassSurfaceModifier(reduceTransparency: reduceTransparency, interactive: true))
            .accessibilityLabel("Stream Controls")
            .accessibilityHint("Opens menu for keyboard, stats, scaling, or disconnecting")
        }
    }

    private var statsPill: some View {
        let stats = session.stats
        let resText = stats.width > 0 ? "\(stats.width)×\(stats.height)" : "—"
        let codecText = stats.codecName.isEmpty ? "Video" : stats.codecName
        let fpsText = stats.renderedFPS > 0 ? String(format: "%.0f fps", stats.renderedFPS) : "— fps"
        let decodeText = stats.decodeLatencyMs > 0 ? String(format: "%.1f ms", stats.decodeLatencyMs) : "— ms"
        let rttText = stats.networkRTTMs > 0 ? "\(stats.networkRTTMs) ms RTT" : "—"
        let dropText = stats.droppedFrames > 0 ? String(format: " · %d dropped (%.1f%%)", stats.droppedFrames, stats.droppedPercent) : ""

        return Text("\(resText) · \(codecText) · \(fpsText) · \(decodeText) · \(rttText)\(dropText)")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .modifier(GlassSurfaceModifier(reduceTransparency: reduceTransparency, interactive: false))
            .accessibilityLabel("Stream stats: \(resText), \(codecText), \(fpsText), decode latency \(decodeText), network latency \(rttText)")
    }

    private func audioMutedNotice(message: String) -> some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 10) {
                Label(message, systemImage: "speaker.slash.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                Button("Retry") {
                    session.retryAudio()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Retry audio")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .modifier(GlassSurfaceModifier(reduceTransparency: reduceTransparency, interactive: false))
        }
    }

    private func warningPill(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(.orange)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .modifier(GlassSurfaceModifier(reduceTransparency: reduceTransparency, interactive: false))
    }

    @ViewBuilder
    private var statusOverlayCard: some View {
        switch session.state {
        case .connecting(let stage):
            VStack(spacing: 14) {
                ProgressView()
                Text(stage)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Button("Cancel", role: .cancel) {
                    onDisconnect()
                }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
            }
            .padding(20)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))

        case .reconnecting:
            VStack(spacing: 14) {
                ProgressView()
                Text("Resuming \(session.app?.title ?? "stream")…")
                    .font(.headline)
                Button("End Session", role: .destructive) {
                    onDisconnect()
                }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
            }
            .padding(20)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))

        case .pausedForResume:
            VStack(spacing: 14) {
                Image(systemName: "pause.circle.fill")
                    .font(.title)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)

                Text("Stream Paused")
                    .font(.headline)

                Text("Resume \(session.app?.title ?? "your app") on \(session.host?.name ?? "your PC"), or end the session.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                HStack(spacing: 12) {
                    Button {
                        onResumeAfterBackground()
                    } label: {
                        Label("Resume", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: 44)

                    Button("Disconnect") {
                        onDisconnect()
                    }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
                }

                Button("Quit App on PC", role: .destructive) {
                    onQuitAndDisconnect()
                }
                .font(.subheadline)
                .frame(minHeight: 44)
            }
            .padding(20)
            .frame(maxWidth: 420)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))

        case .ended(let error):
            if let error {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title)
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)

                    Text(error.title)
                        .font(.headline)

                    Text(error.localizedDescription)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    Button("Close") {
                        onDisconnect()
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: 44)
                }
                .padding(20)
                .frame(maxWidth: 420)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            }

        default:
            EmptyView()
        }
    }

    private func foldCardOffsetY(reserved: ReservedRegionInsets, height: CGFloat) -> CGFloat {
        guard let foldY = reserved.horizontalFoldMidY else { return 0 }
        return -(height / 2.0 - foldY / 2.0)
    }
}

private struct GlassSurfaceModifier: ViewModifier {
    let reduceTransparency: Bool
    let interactive: Bool

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Color(.systemBackground), in: Capsule())
                .overlay(Capsule().strokeBorder(Color(.separator), lineWidth: 1))
        } else if interactive {
            content.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content.glassEffect(.regular, in: .capsule)
        }
    }
}
