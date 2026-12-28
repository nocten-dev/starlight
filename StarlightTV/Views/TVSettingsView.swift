import StarlightCore
import SwiftUI

struct TVSettingsView: View {
    @Bindable var model: AppModel
    @State private var draft: StreamSettings

    init(model: AppModel) {
        self.model = model
        _draft = State(initialValue: model.settings)
    }

    private var resolutionBinding: Binding<ResolutionPreset> {
        Binding(
            get: { TVSettingsPolicy.resolvedResolution(draft.resolution, nativeSize: model.scenePixelSize) },
            set: { TVSettingsPolicy.applyResolution($0, to: &draft) }
        )
    }

    private var frameRateBinding: Binding<FrameRateOption> {
        Binding(
            get: { TVSettingsPolicy.resolvedFrameRate(draft.fps, maxDisplayFPS: model.maxDisplayFPS) },
            set: { TVSettingsPolicy.applyFrameRate($0, to: &draft) }
        )
    }

    private var bitrateBinding: Binding<TVBitrateChoice> {
        Binding(
            get: { TVSettingsPolicy.bitrateChoice(for: draft) },
            set: { TVSettingsPolicy.applyBitrateChoice($0, to: &draft) }
        )
    }

    var body: some View {
        Form {
            Section {
                Picker("Resolution", selection: resolutionBinding) {
                    ForEach(TVSettingsPolicy.resolutions) { preset in
                        let dims = preset.dimensions(shape: .widescreen, nativeSize: model.scenePixelSize)
                        Text("\(preset.title) (\(String(dims.width))x\(String(dims.height)))").tag(preset)
                    }
                }
                .accessibilityIdentifier("tv-settings-resolution")

                Picker("Frame Rate", selection: frameRateBinding) {
                    ForEach(TVSettingsPolicy.frameRates(maxDisplayFPS: model.maxDisplayFPS)) { option in
                        Text(option.title).tag(option)
                    }
                }
                .accessibilityIdentifier("tv-settings-fps")

                Picker("Video Bitrate", selection: bitrateBinding) {
                    Text(TVSettingsPolicy.autoBitrateLabel(for: draft, nativeSize: model.scenePixelSize))
                        .tag(TVBitrateChoice.automatic)
                    ForEach(TVSettingsPolicy.manualBitrateStepsKbps, id: \.self) { kbps in
                        Text(StreamSettings.formatBitrate(kbps: kbps))
                            .tag(TVBitrateChoice.manual(kbps))
                    }
                }
                .accessibilityIdentifier("tv-settings-bitrate")

                Picker("Preferred Codec", selection: $draft.codec) {
                    ForEach(TVSettingsPolicy.codecs) { codec in
                        Text(codec.title).tag(codec)
                    }
                }
                .accessibilityIdentifier("tv-settings-codec")

                Toggle("Enable HDR", isOn: $draft.enableHDR)
                    .disabled(!model.displaySupportsHDR && !model.demoMode)
                    .accessibilityIdentifier("tv-settings-hdr")
            } header: {
                Text("Video")
            } footer: {
                if model.displaySupportsHDR || model.demoMode {
                    Text("HDR requests 10-bit HEVC or AV1 with BT.2020 PQ metadata and falls back to SDR when unsupported by the host.")
                } else {
                    Text("This TV output does not report HDR support, so streams use SDR automatically.")
                }
            }

            Section("Audio") {
                Picker("Audio Channels", selection: $draft.audioChannels) {
                    ForEach(TVSettingsPolicy.audioChannels) { config in
                        Text(config.title).tag(config)
                    }
                }
                .accessibilityIdentifier("tv-settings-audio-channels")

                Toggle("Play Audio on PC", isOn: $draft.playAudioOnPC)
                    .accessibilityIdentifier("tv-settings-play-audio-on-pc")
            }

            Section {
                Toggle("Sync with iCloud", isOn: $draft.iCloudSyncEnabled)
                    .accessibilityIdentifier("tv-settings-icloud-sync")
            } header: {
                Text("iCloud")
            } footer: {
                Text("Keeps saved PCs and shared stream preferences in sync across your Apple devices. Resolution, frame rate, and bitrate stay local to this Apple TV.")
            }

            Section("About") {
                LabeledContent("Client ID", value: model.clientUniqueIdPreview)
                LabeledContent("Version", value: appVersionString)
                LabeledContent("License", value: "GPL-3.0")
            }
        }
        .navigationTitle("Settings")
        .onChange(of: draft) { _, updated in
            model.updateSettings(updated)
        }
    }

    private var appVersionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(short) (\(build))"
    }
}
