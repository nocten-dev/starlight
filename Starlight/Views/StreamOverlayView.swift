import SwiftUI

struct StreamOverlayView: View {
    let session: MoonlightSession
    let showStatsOverlay: Bool
    let onResumeAfterBackground: () -> Void
    let onDisconnect: () -> Void
    let onQuitAndDisconnect: () -> Void
    /// Set when the host refused the launch because it still runs another session.
    var blockedByRunningTitle: String?
    var onQuitRunningAndClose: () -> Void = {}

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GeometryReader { proxy in
            let reserved = ReservedRegionInsets.compute(from: proxy)
            let topPad = max(12, reserved.topExtra)
            let leadingPad = max(12, reserved.leadingExtra)
            let trailingPad = max(12, reserved.trailingExtra)
            let bottomPad = max(12, reserved.bottomExtra)

            ZStack {
                VStack(spacing: 10) {
                    if showStatsOverlay && session.state == .streaming {
                        HStack {
                            statsPill
                            Spacer(minLength: 0)
                        }
                    }

                    if let notice = session.audioState.noticeMessage, session.state == .streaming {
                        HStack {
                            audioMutedNotice(message: notice)
                            Spacer(minLength: 0)
                        }
                    }

                    if session.stats.isSlowConnection && session.state == .streaming {
                        HStack {
                            warningPill("Slow connection to PC, reduce your bitrate", symbol: "exclamationmark.triangle.fill")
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
    }

    private var statsPill: some View {
        let lines = session.stats.overlayLines

        return VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .modifier(GlassSurfaceModifier(reduceTransparency: reduceTransparency, interactive: false, rounded: true))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stream stats: \(lines.joined(separator: ", "))")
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

        case .ended where blockedByRunningTitle != nil:
            VStack(spacing: 14) {
                Image(systemName: "play.circle.fill")
                    .font(.title)
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)

                Text("Session Still Running")
                    .font(.headline)

                Text("\(session.host?.name ?? "Your PC") still has \(blockedByRunningTitle ?? "another app") running from an earlier stream and won't start a new one until it's quit.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                HStack(spacing: 12) {
                    Button("Close") {
                        onDisconnect()
                    }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)

                    Button("Quit \(blockedByRunningTitle ?? "It")", role: .destructive) {
                        onQuitRunningAndClose()
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: 44)
                }
            }
            .padding(20)
            .frame(maxWidth: 420)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))

        case .ended(let error):
            if let error {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title)
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)

                    Text(error.title)
                        .font(.headline)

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
        guard let foldY = reserved.horizontalFoldMidY, foldY > 0, foldY < height else { return 0 }
        return -(height / 2.0 - foldY / 2.0)
    }
}

private struct GlassSurfaceModifier: ViewModifier {
    let reduceTransparency: Bool
    let interactive: Bool
    var rounded = false

    private static let corner: CGFloat = 16

    func body(content: Content) -> some View {
        if reduceTransparency {
            if rounded {
                content
                    .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: Self.corner))
                    .overlay(RoundedRectangle(cornerRadius: Self.corner).strokeBorder(Color(.separator), lineWidth: 1))
            } else {
                content
                    .background(Color(.systemBackground), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color(.separator), lineWidth: 1))
            }
        } else if rounded {
            content.glassEffect(.regular, in: .rect(cornerRadius: Self.corner))
        } else if interactive {
            content.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content.glassEffect(.regular, in: .capsule)
        }
    }
}
