import StarlightCore
import SwiftUI

struct MacSettingsView: View {
    private enum SectionTab: String, CaseIterable, Identifiable {
        case video = "Video"
        case audioAndInput = "Audio & Input"
        case networkAndAbout = "Network & About"

        var id: String { rawValue }
    }

    private enum FrameRatePickerChoice: Hashable {
        case preset(FrameRateOption)
        case custom
    }

    @Bindable var model: AppModel
    var showsDoneButton = false
    @Environment(\.dismiss) private var dismiss
    @State private var draft: StreamSettings
    @State private var selectedTab: SectionTab = .video
    @State private var customFPSSelected = false

    init(model: AppModel, showsDoneButton: Bool = false) {
        self.model = model
        self.showsDoneButton = showsDoneButton
        _draft = State(initialValue: model.settings)
    }

    private var availableFrameRates: [FrameRateOption] {
        FrameRateOption.supported(maxDisplayFPS: model.maxDisplayFPS)
    }

    private var showingCustomFPS: Bool {
        customFPSSelected || !availableFrameRates.contains(draft.video.fps)
    }

    private var fpsSelection: Binding<FrameRatePickerChoice> {
        Binding(
            get: {
                showingCustomFPS ? .custom : .preset(draft.video.fps)
            },
            set: { choice in
                switch choice {
                case .preset(let option):
                    customFPSSelected = false
                    draft.video.fps = option
                case .custom:
                    customFPSSelected = true
                }
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Settings Section", selection: $selectedTab) {
                ForEach(SectionTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 8)

            Group {
                switch selectedTab {
                case .video:
                    videoTab
                case .audioAndInput:
                    audioAndInputTab
                case .networkAndAbout:
                    networkAndAboutTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if showsDoneButton {
                Divider()
                HStack {
                    Spacer()
                    Button("Done") {
                        model.updateSettings(draft)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
        .frame(width: 540, height: showsDoneButton ? 555 : 505)
        .onChange(of: draft) { _, updated in
            model.updateSettings(updated)
        }
    }

    private func dimensions(for preset: ResolutionPreset, sizes: StreamScreenSizes) -> (width: Int, height: Int) {
        var shown = draft.video
        shown.resolution = preset
        return shown.dimensions(nativeSize: sizes.native, safeAreaSize: sizes.safeArea)
    }

    private var videoTab: some View {
        let sizes = model.sceneStreamSizes
        let currentDims = draft.video.dimensions(nativeSize: sizes.native, safeAreaSize: sizes.safeArea)
        let shownKbps = draft.video.resolvedBitrateKbps(width: currentDims.width, height: currentDims.height)
        let shownText = StreamSettings.formatBitrate(kbps: shownKbps)
        let bitrateLabel = draft.video.hasManualBitrateOverride ? shownText : "Auto, \(shownText)"

        return Form {
            Section {
                if draft.video.resolution != .custom {
                    Picker("Picture", selection: $draft.video.shape) {
                        ForEach(VideoShape.allCases) { shape in
                            let d = ResolutionPreset.fullNative.dimensions(shape: shape, nativeSize: sizes.native, safeAreaSize: sizes.safeArea)
                            Text("\(shape.title) (\(d.width)×\(d.height))").tag(shape)
                        }
                    }
                    .onChange(of: draft.video.shape) { _, _ in
                        draft.video.resetBitrateToAutomatic()
                    }
                }

                Picker("Resolution", selection: $draft.video.resolution) {
                    ForEach(ResolutionPreset.qualities) { preset in
                        let d = dimensions(for: preset, sizes: sizes)
                        Text("\(preset.title) (\(d.width)×\(d.height))").tag(preset)
                    }
                }
                .onChange(of: draft.video.resolution) { _, _ in
                    draft.video.resetBitrateToAutomatic()
                }

                if draft.video.resolution == .custom {
                    Stepper("Width: \(currentDims.width) px", value: $draft.video.customWidth, in: 640...7680, step: 8)
                    Stepper("Height: \(currentDims.height) px", value: $draft.video.customHeight, in: 360...4320, step: 8)
                }

                Text(VideoShape.hostHint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Picker("Frame Rate", selection: fpsSelection) {
                    ForEach(availableFrameRates) { option in
                        Text(option.title).tag(FrameRatePickerChoice.preset(option))
                    }
                    Text("Custom (\(draft.video.fps.rawValue) fps)").tag(FrameRatePickerChoice.custom)
                }
                .onChange(of: draft.video.fps) { _, _ in
                    draft.video.resetBitrateToAutomatic()
                }

                if showingCustomFPS {
                    HStack {
                        Text("Custom Frame Rate")
                        Spacer()
                        TextField(
                            "FPS",
                            value: Binding(
                                get: { draft.video.fps.rawValue },
                                set: { draft.video.fps = FrameRateOption($0) }
                            ),
                            format: .number
                        )
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(width: 60)
                        Text("fps")
                            .foregroundStyle(.secondary)
                        Stepper(
                            "",
                            value: Binding(
                                get: { draft.video.fps.rawValue },
                                set: { draft.video.fps = FrameRateOption($0) }
                            ),
                            in: FrameRateOption.minFPS...FrameRateOption.maxFPS,
                            step: 1
                        )
                        .labelsHidden()
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Video Bitrate")
                        Spacer()
                        Text(bitrateLabel)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }

                    Slider(
                        value: Binding(
                            get: { Double(StreamSettings.bitrateStepIndex(for: shownKbps)) },
                            set: { idx in
                                draft.video.applyBitrateSlider(stepIndex: Int(idx.rounded()), shownKbps: shownKbps)
                            }
                        ),
                        in: 0...Double(StreamSettings.bitrateStepsKbps.count - 1),
                        step: 1
                    )

                    if draft.video.hasManualBitrateOverride {
                        Button("Reset to Automatic") {
                            draft.video.resetBitrateToAutomatic()
                        }
                        .font(.footnote)
                    }
                }

                Picker("Preferred Codec", selection: $draft.codec) {
                    ForEach(VideoCodecPreference.allCases) { codec in
                        Text(codec.title).tag(codec)
                    }
                }

                Toggle("Enable HDR", isOn: $draft.enableHDR)
                    .disabled(!model.displaySupportsHDR)

                Toggle("Full Color Range", isOn: $draft.fullColorRange)

                Picker("Frame Pacing", selection: $draft.framePacing) {
                    ForEach(FramePacingMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                Picker("Video Scaling", selection: $draft.videoScaling) {
                    ForEach(VideoScalingMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
            } footer: {
                if model.displaySupportsHDR {
                    Text("HDR requests 10-bit HEVC or AV1 with BT.2020 PQ metadata and falls back to SDR when unsupported by the host. Full color range uses 0-255 levels instead of 16-235 when supported by the host.")
                } else {
                    Text("This display does not report EDR headroom, so streams use SDR automatically. Full color range uses 0-255 levels instead of 16-235 when supported by the host.")
                }
            }
        }
        .formStyle(.grouped)
    }

    private var audioAndInputTab: some View {
        Form {
            Section("Audio") {
                Picker("Audio Channels", selection: $draft.audioChannels) {
                    ForEach(AudioChannelConfiguration.allCases) { config in
                        Text(config.title).tag(config)
                    }
                }

                Toggle("Play Audio on PC", isOn: $draft.playAudioOnPC)
            }

            Section {
                Toggle("Multi-Controller Mode", isOn: $draft.multiController)
                Toggle("Swap A/B and X/Y Buttons", isOn: $draft.swapABXYButtons)
            } header: {
                Text("Controllers")
            } footer: {
                Text("Press L1 + R1 + Start + Select on a gamepad or use the Stream menu to disconnect.")
            }

            Section("Stream") {
                Toggle("Optimize Game Settings", isOn: $draft.optimizeGameSettings)
                Toggle("Show Performance Stats", isOn: $draft.showStatsOverlay)
                Toggle("Open streams in a new window", isOn: $draft.openStreamInNewWindow)
                Picker("Stream Controls", selection: $draft.railMode) {
                    ForEach(StreamRailMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
            }

            Section("Keyboard Shortcuts While Streaming") {
                ForEach(MacStreamShortcut.allCases) { shortcut in
                    LabeledContent(shortcut.title, value: shortcut.keysLabel)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var networkAndAboutTab: some View {
        Form {
            Section {
                Picker("Connection", selection: $draft.networkMode) {
                    ForEach(StreamNetworkMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                HStack {
                    Button("Test Network") {
                        Task { await model.runNetworkTest() }
                    }
                    .disabled(model.isRunningNetworkTest)
                    if model.isRunningNetworkTest {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Spacer()
                    Link("Connection Help", destination: NetworkTester.helpURL)
                }
            } header: {
                Text("Network")
            } footer: {
                Text("Automatic switches to remote mode with smaller packets when a VPN is active.")
            }

            Section {
                Toggle("Sync with iCloud", isOn: $draft.iCloudSyncEnabled)
            } header: {
                Text("iCloud")
            } footer: {
                Text("Keeps saved PCs and shared stream preferences in sync across your Apple devices. Per-device resolution, frame rate, bitrate, and window preference stay local.")
            }

            Section("About") {
                LabeledContent("Client ID", value: model.clientUniqueIdPreview)
                LabeledContent("Version", value: appVersionString)
                LabeledContent("License", value: "GPL-3.0")
            }
        }
        .formStyle(.grouped)
    }

    private var appVersionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(short) (\(build))"
    }
}
