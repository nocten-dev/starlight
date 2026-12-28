import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var draft: StreamSettings
    @State private var isEditingControls = false

    init(model: AppModel) {
        self.model = model
        self._draft = State(initialValue: model.settings)
    }

    private var availableFrameRates: [FrameRateOption] {
        FrameRateOption.supported(maxDisplayFPS: model.maxDisplayFPS)
    }

    var body: some View {
        NavigationStack {
            Form {
                if model.hasHinge {
                    Section {
                        VideoProfileRows(
                            profile: $draft.video,
                            sizes: model.screenSizes(for: .outer),
                            frameRates: availableFrameRates,
                            idPrefix: "outer-"
                        )
                    } header: {
                        Text(StreamScreen.outer.title)
                    }

                    Section {
                        VideoProfileRows(
                            profile: $draft.innerVideo,
                            sizes: model.screenSizes(for: .inner),
                            frameRates: availableFrameRates,
                            idPrefix: "inner-"
                        )
                    } header: {
                        Text(StreamScreen.inner.title)
                    } footer: {
                        Text("Each screen keeps its own resolution, frame rate and bitrate. A stream uses the ones for the screen it starts on and keeps them when you fold or unfold.")
                    }
                }

                Section {
                    if !model.hasHinge {
                        VideoProfileRows(
                            profile: $draft.video,
                            sizes: StreamScreenSizes(native: model.scenePixelSize, safeArea: model.sceneSafeAreaPixelSize),
                            frameRates: availableFrameRates,
                            idPrefix: ""
                        )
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
                } header: {
                    Text("Video")
                } footer: {
                    if model.displaySupportsHDR {
                        Text("HDR requests 10-bit HEVC or AV1 with BT.2020 PQ metadata and falls back to SDR automatically when unsupported by the host. Full color range uses 0-255 levels instead of 16-235 when supported by the host.")
                    } else {
                        Text("This display does not report EDR headroom, so streams use SDR automatically. Full color range uses 0-255 levels instead of 16-235 when supported by the host.")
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

                    Button {
                        isEditingControls = true
                    } label: {
                        Label("Edit Controls", systemImage: "slider.horizontal.3")
                    }
                    .accessibilityIdentifier("edit-controls-button")

                    Picker("Rail", selection: $draft.railMode) {
                        ForEach(StreamRailMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .accessibilityIdentifier("rail-mode")

                    Toggle("Multi-Controller Mode", isOn: $draft.multiController)
                    Toggle("Swap A/B and X/Y Buttons", isOn: $draft.swapABXYButtons)
                    Toggle("Browse Apps with a Controller", isOn: $draft.controllerBrowsing)
                        .accessibilityIdentifier("controller-browsing-toggle")
                } header: {
                    Text("Input & Controls")
                } footer: {
                    Text("In Trackpad mode, drag moves the cursor relatively. In Touchscreen mode, taps map directly to screen coordinates. Native Touch sends multi-touch directly to Sunshine and falls back to Touchscreen on hosts without touch support. Press L1 + R1 + Start + Select on a gamepad or swipe from the left edge to disconnect. With Browse Apps on, the d-pad or left stick moves through the app tiles, A starts the highlighted app and B clears the highlight.")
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
                    Toggle("Picture in Picture", isOn: $draft.enablePictureInPicture)
                        .accessibilityIdentifier("pip-toggle")

                    Picker("Background Grace Period", selection: $draft.backgroundGracePeriod) {
                        ForEach(BackgroundGracePeriod.allCases) { period in
                            Text(period.title).tag(period)
                        }
                    }
                    .accessibilityIdentifier("background-grace-period")
                } header: {
                    Text("Background")
                } footer: {
                    Text("Moves the live stream to Picture in Picture when you leave Starlight, or keeps the session alive for the grace period when Picture in Picture is unavailable.")
                }

                Section {
                    Toggle("Sync with iCloud", isOn: $draft.iCloudSyncEnabled)
                        .accessibilityIdentifier("icloud-sync-toggle")
                } header: {
                    Text("iCloud")
                } footer: {
                    Text("Syncs your PCs, pairing state, and general settings across your devices; display and control layouts stay local.")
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
            .onChange(of: draft) { _, updated in
                model.updateSettings(updated)
            }
            .onChange(of: model.settings) { _, latest in
                if draft != latest {
                    draft = latest
                }
            }
            .fullScreenCover(isPresented: $isEditingControls) {
                SettingsControlsEditorView(model: model, settings: $draft)
            }
        }
    }

    private var appVersionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(short) (\(build))"
    }
}

private enum FrameRatePickerChoice: Hashable {
    case preset(FrameRateOption)
    case custom
}

private struct VideoProfileRows: View {
    @Binding var profile: VideoProfile
    let sizes: StreamScreenSizes
    let frameRates: [FrameRateOption]
    let idPrefix: String
    @State private var customFPSSelected = false

    private var showingCustomFPS: Bool {
        customFPSSelected || !frameRates.contains(profile.fps)
    }

    private var fpsSelection: Binding<FrameRatePickerChoice> {
        Binding(
            get: {
                showingCustomFPS ? .custom : .preset(profile.fps)
            },
            set: { choice in
                switch choice {
                case .preset(let option):
                    customFPSSelected = false
                    profile.fps = option
                case .custom:
                    customFPSSelected = true
                }
            }
        )
    }

    var body: some View {
        let nativeDims = ResolutionPreset.fullNative.dimensions(nativeSize: sizes.native, safeAreaSize: sizes.safeArea)
        let safeDims = ResolutionPreset.safeArea.dimensions(nativeSize: sizes.native, safeAreaSize: sizes.safeArea)
        let customDims = ResolutionPreset.custom.dimensions(
            nativeSize: sizes.native,
            customWidth: profile.customWidth,
            customHeight: profile.customHeight
        )
        let currentDims = profile.resolution.dimensions(
            nativeSize: sizes.native,
            safeAreaSize: sizes.safeArea,
            customWidth: profile.customWidth,
            customHeight: profile.customHeight
        )

        Picker("Resolution", selection: $profile.resolution) {
            ForEach(ResolutionPreset.allCases) { preset in
                switch preset {
                case .fullNative:
                    Text("Native (\(nativeDims.width)×\(nativeDims.height))").tag(preset)
                case .safeArea:
                    Text("Safe Area (\(safeDims.width)×\(safeDims.height))").tag(preset)
                case .custom:
                    Text("Custom (\(customDims.width)×\(customDims.height))").tag(preset)
                default:
                    let d = preset.dimensions(nativeSize: sizes.native)
                    Text("\(preset.title) (\(d.width)×\(d.height))").tag(preset)
                }
            }
        }
        .accessibilityIdentifier("\(idPrefix)resolution")
        .onChange(of: profile.resolution) { _, _ in
            profile.resetBitrateToAutomatic()
        }

        if profile.resolution == .custom {
            Stepper("Width: \(customDims.width) px", value: $profile.customWidth, in: 640...7680, step: 8)
            Stepper("Height: \(customDims.height) px", value: $profile.customHeight, in: 360...4320, step: 8)
        }

        Picker("Frame Rate", selection: fpsSelection) {
            ForEach(frameRates) { option in
                Text(option.title).tag(FrameRatePickerChoice.preset(option))
            }
            Text("Custom (\(profile.fps.rawValue) fps)").tag(FrameRatePickerChoice.custom)
        }
        .onChange(of: profile.fps) { _, _ in
            profile.resetBitrateToAutomatic()
        }

        if showingCustomFPS {
            HStack {
                Text("Custom Frame Rate")
                Spacer()
                TextField(
                    "FPS",
                    value: Binding(
                        get: { profile.fps.rawValue },
                        set: { profile.fps = FrameRateOption($0) }
                    ),
                    format: .number
                )
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 60)
                Text("fps")
                    .foregroundStyle(.secondary)
                Stepper(
                    "",
                    value: Binding(
                        get: { profile.fps.rawValue },
                        set: { profile.fps = FrameRateOption($0) }
                    ),
                    in: FrameRateOption.minFPS...FrameRateOption.maxFPS,
                    step: 1
                )
                .labelsHidden()
            }
        }

        let shownKbps = profile.resolvedBitrateKbps(width: currentDims.width, height: currentDims.height)
        let shownText = StreamSettings.formatBitrate(kbps: shownKbps)
        let rowText = profile.hasManualBitrateOverride ? shownText : "Auto, \(shownText)"

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Video Bitrate")
                Spacer()
                Text(rowText)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .accessibilityIdentifier("\(idPrefix)bitrate-value")
            }

            Slider(
                value: Binding(
                    get: { Double(StreamSettings.bitrateStepIndex(for: shownKbps)) },
                    set: { idx in
                        profile.applyBitrateSlider(stepIndex: Int(idx.rounded()), shownKbps: shownKbps)
                    }
                ),
                in: 0...Double(StreamSettings.bitrateStepsKbps.count - 1),
                step: 1
            )
            .accessibilityLabel("Video bitrate")
            .accessibilityIdentifier("\(idPrefix)bitrate-slider")
            .accessibilityValue(rowText)

            if profile.hasManualBitrateOverride {
                Button("Reset to Automatic") {
                    profile.resetBitrateToAutomatic()
                }
                .font(.footnote)
                .accessibilityIdentifier("\(idPrefix)bitrate-reset")
            }
        }
        .padding(.vertical, 4)
    }
}
