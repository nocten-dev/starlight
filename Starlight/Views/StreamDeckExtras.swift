import SwiftUI

struct StreamDeckSwitcher: View {
    let modes: [StreamDeckMode]
    @Binding var selection: StreamDeckMode
    var compact = false

    var body: some View {
        let buttonSize: CGFloat = compact ? 34 : 38
        let spacing: CGFloat = compact ? 2 : 4

        HStack(spacing: spacing) {
            ForEach(modes) { mode in
                let isSelected = selection == mode
                Button {
                    selection = mode
                } label: {
                    Image(systemName: mode.symbolName)
                        .font(.system(size: compact ? 14 : 15, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.white.opacity(0.82))
                        .frame(width: buttonSize, height: buttonSize)
                        .background(
                            Circle()
                                .fill(isSelected ? Color.accentColor.opacity(0.24) : Color.clear)
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mode.switcherAccessibilityLabel)
                .accessibilityIdentifier("deck-mode-\(mode.rawValue)")
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
            }
        }
        .padding(.horizontal, compact ? 5 : 6)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.72))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
        )
    }
}

struct StreamDeckStatsPanel: View {
    let stats: StreamStats
    var compact = false

    private struct MetricItem: Identifiable {
        let id: String
        let label: String
        let value: String
    }

    private var pictureMetrics: [MetricItem] {
        let resolution = stats.width > 0 && stats.height > 0
            ? "\(stats.width)×\(stats.height)"
            : "-"
        let fpsText = stats.renderedFPS > 0
            ? String(format: "%.0f fps", stats.renderedFPS)
            : "- fps"
        let decodeText = stats.decodeLatencyMs > 0
            ? String(format: "%.1f ms", stats.decodeLatencyMs)
            : "- ms"
        let droppedText = stats.totalFrames > 0
            ? String(format: "%d (%.1f%%)", stats.droppedFrames, stats.droppedPercent)
            : "\(stats.droppedFrames)"
        return [
            MetricItem(id: "resolution", label: "Resolution", value: resolution),
            MetricItem(id: "fps", label: "Frame Rate", value: fpsText),
            MetricItem(id: "decode", label: "Decode Time", value: decodeText),
            MetricItem(id: "dropped", label: "Dropped Frames", value: droppedText)
        ]
    }

    private var networkMetrics: [MetricItem] {
        let bitrateText = StreamStats.formatBitrate(kbps: stats.bitrateKbps)
        let rttText = stats.networkRTTMs > 0
            ? "\(stats.networkRTTMs) ± \(stats.networkRTTVarianceMs) ms"
            : "-"
        let idrText = "\(stats.idrRequests)"
        let audioText = stats.audioActive
            ? String(format: "%.1f%% loss", stats.audioLossPercent)
            : "Muted"
        return [
            MetricItem(id: "bitrate", label: "Bitrate", value: bitrateText),
            MetricItem(id: "rtt", label: "Network RTT", value: rttText),
            MetricItem(id: "idr", label: "IDR Requests", value: idrText),
            MetricItem(id: "audio", label: "Audio", value: audioText)
        ]
    }

    var body: some View {
        let items = pictureMetrics + networkMetrics
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: compact ? 8 : 12),
            count: compact ? 4 : 2
        )

        VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            HStack {
                Text("Stream Stats")
                    .font(compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 8)
                if !stats.codecName.isEmpty {
                    Text(stats.isHDRActive ? "\(stats.codecName) HDR" : stats.codecName)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.7))
                }
            }

            LazyVGrid(columns: columns, spacing: compact ? 8 : 10) {
                ForEach(items) { item in
                    metricCard(item, compact: compact)
                }
            }
        }
        .padding(compact ? 12 : 16)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(Color.black.opacity(compact ? 0.78 : 0.45))
                .overlay(
                    RoundedRectangle(cornerRadius: 18)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                )
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("deck-stats-panel")
    }

    static func sidebarColumnMetrics(stats: StreamStats) -> (left: [(String, String)], right: [(String, String)]) {
        let resolution = stats.width > 0 && stats.height > 0
            ? "\(stats.width)×\(stats.height)"
            : "-"
        let fpsText = stats.renderedFPS > 0
            ? String(format: "%.0f fps", stats.renderedFPS)
            : "- fps"
        let decodeText = stats.decodeLatencyMs > 0
            ? String(format: "%.1f ms", stats.decodeLatencyMs)
            : "- ms"
        let droppedText = stats.totalFrames > 0
            ? String(format: "%d (%.1f%%)", stats.droppedFrames, stats.droppedPercent)
            : "\(stats.droppedFrames)"
        let bitrateText = StreamStats.formatBitrate(kbps: stats.bitrateKbps)
        let rttText = stats.networkRTTMs > 0
            ? "\(stats.networkRTTMs) ± \(stats.networkRTTVarianceMs) ms"
            : "-"
        let idrText = "\(stats.idrRequests)"
        let audioText = stats.audioActive
            ? String(format: "%.1f%% loss", stats.audioLossPercent)
            : "Muted"

        return (
            left: [
                ("Resolution", resolution),
                ("Frame Rate", fpsText),
                ("Decode Time", decodeText),
                ("Dropped Frames", droppedText)
            ],
            right: [
                ("Bitrate", bitrateText),
                ("Network RTT", rttText),
                ("IDR Requests", idrText),
                ("Audio", audioText)
            ]
        )
    }

    private func metricCard(_ item: MetricItem, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.68))
                .lineLimit(1)
            Text(item.value)
                .font(compact ? .footnote.weight(.semibold).monospacedDigit() : .body.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, compact ? 8 : 12)
        .padding(.vertical, compact ? 6 : 10)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.white.opacity(0.08))
        )
    }
}

struct StreamBookDeck<Gamepad: View, Trackpad: View>: View {
    let columnWidth: CGFloat
    let stats: StreamStats
    let availableModes: [StreamDeckMode]
    @Binding var mode: StreamDeckMode
    @Binding var showSoftwareKeyboard: Bool
    @ViewBuilder let gamepad: () -> Gamepad
    @ViewBuilder let trackpad: () -> Trackpad

    var body: some View {
        ZStack(alignment: .topTrailing) {
            switch mode {
            case .gamepad:
                gamepad()
            case .stats:
                bookStatsColumns
            case .trackpad:
                bookTrackpadColumns
            case .keyboard:
                bookKeyboardColumns
            case .none:
                EmptyView()
            }

            if !availableModes.isEmpty {
                StreamDeckSwitcher(modes: availableModes, selection: $mode, compact: true)
                    .frame(width: columnWidth)
                    .padding(.top, mode == .gamepad ? 74 : 16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bookStatsColumns: some View {
        let columns = StreamDeckStatsPanel.sidebarColumnMetrics(stats: stats)
        return HStack(spacing: 0) {
            sidebarMetricsColumn(title: "Picture", metrics: columns.left)
                .frame(width: columnWidth)
                .padding(.top, 16)

            Spacer(minLength: 0)

            sidebarMetricsColumn(title: "Network", metrics: columns.right)
                .frame(width: columnWidth)
                .padding(.top, 68)
        }
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("deck-stats-panel")
    }

    private func sidebarMetricsColumn(title: String, metrics: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.75))
                .padding(.horizontal, 4)

            ForEach(metrics, id: \.0) { label, value in
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                    Text(value)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.white.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                        )
                )
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
    }

    private var bookTrackpadColumns: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)

            ZStack {
                RoundedRectangle(cornerRadius: 18)
                    .fill(Color.white.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18)
                            .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                    )
                Text("Drag to move, tap to click, two fingers to scroll")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(14)
                    .allowsHitTesting(false)
                trackpad()
            }
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .padding(.horizontal, 10)
            .padding(.top, 68)
            .padding(.bottom, 16)
            .frame(width: columnWidth)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bookKeyboardColumns: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)

            VStack(spacing: 12) {
                Spacer(minLength: 0)
                Image(systemName: showSoftwareKeyboard ? "keyboard.fill" : "keyboard")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(showSoftwareKeyboard ? "Typing goes to the PC" : "Keyboard hidden")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if !showSoftwareKeyboard {
                    Button("Show Keyboard") {
                        showSoftwareKeyboard = true
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .frame(minHeight: 40)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.top, 68)
            .frame(width: columnWidth)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct StreamTentExtrasOverlay: View {
    let stats: StreamStats
    let mode: StreamDeckMode
    @Binding var showSoftwareKeyboard: Bool

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            switch mode {
            case .stats:
                StreamDeckStatsPanel(stats: stats, compact: true)
                    .frame(maxWidth: 560)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
            case .keyboard:
                HStack(spacing: 12) {
                    Image(systemName: showSoftwareKeyboard ? "keyboard.fill" : "keyboard")
                        .foregroundStyle(.white.opacity(0.85))
                        .accessibilityHidden(true)
                    Text(showSoftwareKeyboard ? "Typing goes to the PC" : "Keyboard hidden")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                    if !showSoftwareKeyboard {
                        Button("Show Keyboard") {
                            showSoftwareKeyboard = true
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    Capsule()
                        .fill(Color.black.opacity(0.76))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                )
                .padding(.bottom, 12)
            default:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
