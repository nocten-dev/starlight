import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var draft: StreamSettings

    init(model: AppModel) {
        self.model = model
        self._draft = State(initialValue: model.settings)
    }

    private var availableFrameRates: [FrameRateOption] {
        FrameRateOption.supported(maxDisplayFPS: model.maxDisplayFPS)
    }

    var body: some View {
        let nativePixels = model.scenePixelSize
        let safePixels = model.sceneSafeAreaPixelSize
        let nativeDims = ResolutionPreset.fullNative.dimensions(nativeSize: nativePixels, safeAreaSize: safePixels)
        let safeDims = ResolutionPreset.safeArea.dimensions(nativeSize: nativePixels, safeAreaSize: safePixels)

        NavigationStack {
            Form {
                Section {
                    Picker("Resolution", selection: $draft.resolution) {
                        ForEach(ResolutionPreset.allCases) { preset in
                            switch preset {
                            case .fullNative:
                                Text("Native (\(nativeDims.width)×\(nativeDims.height))").tag(preset)
                            case .safeArea:
                                Text("Safe Area (\(safeDims.width)×\(safeDims.height))").tag(preset)
                            case .custom:
                                Text("Custom (\(draft.customWidth)×\(draft.customHeight))").tag(preset)
                            default:
                                let d = preset.dimensions(nativeSize: nativePixels)
                                Text("\(preset.title) (\(d.width)×\(d.height))").tag(preset)
                            }
                        }
                    }

                    if draft.resolution == .custom {
                        Stepper("Width: \(draft.customWidth) px", value: $draft.customWidth, in: 640...7680, step: 16)
                        Stepper("Height: \(draft.customHeight) px", value: $draft.customHeight, in: 360...4320, step: 16)
                    }

                    Picker("Frame Rate", selection: $draft.fps) {
                        ForEach(availableFrameRates) { option in
                            Text(option.title).tag(option)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Video Bitrate")
                            Spacer()
                            Text(draft.formattedBitrate)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }

                        Slider(
                            value: Binding(
                                get: { Double(StreamSettings.bitrateStepIndex(for: draft.bitrateKbps)) },
                                set: { idx in
                                    let clampedIdx = max(0, min(StreamSettings.bitrateStepsKbps.count - 1, Int(idx.rounded())))
                                    draft.bitrateKbps = StreamSettings.bitrateStepsKbps[clampedIdx]
                                    draft.hasManualBitrateOverride = true
                                }
                            ),
                            in: 0...Double(StreamSettings.bitrateStepsKbps.count - 1),
                            step: 1
                        )
                        .accessibilityLabel("Video bitrate")
                        .accessibilityValue(draft.formattedBitrate)
                    }
                    .padding(.vertical, 4)

                    Picker("Preferred Codec", selection: $draft.codec) {
                        ForEach(VideoCodecPreference.allCases) { codec in
                            Text(codec.title).tag(codec)
                        }
                    }

                    Toggle("Enable HDR", isOn: $draft.enableHDR)
                        .disabled(!model.displaySupportsHDR)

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
                } header: {
                    Text("Video")
                } footer: {
                    if model.displaySupportsHDR {
                        Text("HDR requests 10-bit HEVC or AV1 with BT.2020 PQ metadata and falls back to SDR automatically when unsupported by the host.")
                    } else {
                        Text("This display does not report EDR headroom, so streams use SDR automatically.")
                    }
                }

                Section {
                    Picker("Audio Channels", selection: $draft.audioChannels) {
                        ForEach(AudioChannelConfiguration.allCases) { config in
                            Text(config.title).tag(config)
                        }
                    }

                    Toggle("Play Audio on PC", isOn: $draft.playAudioOnPC)
                } header: {
                    Text("Audio")
                } footer: {
                    Text("If another app, a phone call, or a Bluetooth route change holds the audio device, Starlight keeps streaming muted and shows a small notice.")
                }

                Section {
                    Picker("Touch Mode", selection: $draft.touchMode) {
                        ForEach(TouchInputMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }

                    Picker("On-Screen Controls", selection: $draft.onScreenControls) {
                        ForEach(OnScreenControlsLevel.allCases) { level in
                            Text(level.title).tag(level)
                        }
                    }

                    Toggle("Multi-Controller Mode", isOn: $draft.multiController)
                    Toggle("Swap A/B and X/Y Buttons", isOn: $draft.swapABXYButtons)
                } header: {
                    Text("Input & Controls")
                } footer: {
                    Text("In Trackpad mode, drag moves the cursor relatively. In Touchscreen mode, taps map directly to screen coordinates. Press L1 + R1 + Start + Select on a gamepad or swipe from the left edge to disconnect.")
                }

                Section {
                    Picker("Connection", selection: $draft.networkMode) {
                        ForEach(StreamNetworkMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                } header: {
                    Text("Network")
                } footer: {
                    Text("Automatic switches to remote mode with smaller packets when a VPN is active. Pick VPN or Remote if video never arrives over a tunnel the app does not detect, or Local Network to never use it.")
                }

                Section {
                    Toggle("Optimize Game Settings", isOn: $draft.optimizeGameSettings)
                    Toggle("Show Performance Stats", isOn: $draft.showStatsOverlay)

                    Button {
                        Task { await model.runNetworkTest() }
                    } label: {
                        HStack {
                            Label("Test Network", systemImage: "network")
                            Spacer()
                            if model.isRunningNetworkTest {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(model.isRunningNetworkTest)

                    Link(destination: NetworkTester.helpURL) {
                        Label("Connection Help", systemImage: "questionmark.circle")
                    }
                } header: {
                    Text("Host & Diagnostics")
                }

                Section {
                    LabeledContent("Client ID", value: model.clientUniqueIdPreview)
                    LabeledContent("Version", value: appVersionString)
                    LabeledContent("License", value: "GPL-3.0")
                } header: {
                    Text("About")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        model.updateSettings(draft)
                        dismiss()
                    } label: {
                        Label("Done", systemImage: "checkmark")
                    }
                }
            }
            .onChange(of: draft.resolution) { _, _ in
                applyAutomaticBitrate(nativePixels: nativePixels, safePixels: safePixels)
            }
            .onChange(of: draft.fps) { _, _ in
                applyAutomaticBitrate(nativePixels: nativePixels, safePixels: safePixels)
            }
            .onChange(of: draft.customWidth) { _, _ in
                if draft.resolution == .custom {
                    applyAutomaticBitrate(nativePixels: nativePixels, safePixels: safePixels)
                }
            }
            .onChange(of: draft.customHeight) { _, _ in
                if draft.resolution == .custom {
                    applyAutomaticBitrate(nativePixels: nativePixels, safePixels: safePixels)
                }
            }
            .onChange(of: draft) { _, updated in
                model.updateSettings(updated)
            }
        }
    }

    private func applyAutomaticBitrate(nativePixels: CGSize, safePixels: CGSize) {
        let dims = draft.resolution.dimensions(
            nativeSize: nativePixels,
            safeAreaSize: safePixels,
            customWidth: draft.customWidth,
            customHeight: draft.customHeight
        )
        draft.bitrateKbps = StreamSettings.defaultBitrateKbps(
            width: dims.width,
            height: dims.height,
            fps: draft.fps.rawValue
        )
        draft.hasManualBitrateOverride = false
    }

    private var appVersionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(short) (\(build))"
    }
}
