import CoreGraphics
import StarlightCore

enum TVBitrateChoice: Hashable, Sendable {
    case automatic
    case manual(Int)
}

enum TVSettingsPolicy {
    static let resolutions: [ResolutionPreset] = [.p720, .p1080, .p1440, .p4k]

    static let manualBitrateStepsKbps: [Int] = [
        5_000, 10_000, 15_000, 20_000, 30_000, 40_000,
        50_000, 60_000, 80_000, 100_000, 120_000, 150_000
    ]

    static let codecs: [VideoCodecPreference] = VideoCodecPreference.allCases
    static let audioChannels: [AudioChannelConfiguration] = AudioChannelConfiguration.allCases

    static func resolvedResolution(_ preset: ResolutionPreset, nativeSize: CGSize) -> ResolutionPreset {
        if resolutions.contains(preset) {
            return preset
        }
        let maxHeight = max(nativeSize.height, 0)
        if maxHeight >= 2160 {
            return .p4k
        }
        if maxHeight >= 1440 {
            return .p1440
        }
        if maxHeight >= 1080 {
            return .p1080
        }
        return .p720
    }

    static func frameRates(maxDisplayFPS: Int) -> [FrameRateOption] {
        FrameRateOption.supported(maxDisplayFPS: max(60, maxDisplayFPS))
    }

    static func resolvedFrameRate(_ fps: FrameRateOption, maxDisplayFPS: Int) -> FrameRateOption {
        let options = frameRates(maxDisplayFPS: maxDisplayFPS)
        if options.contains(fps) {
            return fps
        }
        return options.min(by: { abs($0.rawValue - fps.rawValue) < abs($1.rawValue - fps.rawValue) }) ?? .fps60
    }

    static func bitrateChoice(for settings: StreamSettings) -> TVBitrateChoice {
        guard settings.hasManualBitrateOverride else { return .automatic }
        let nearest = manualBitrateStepsKbps.min(by: {
            abs($0 - settings.bitrateKbps) < abs($1 - settings.bitrateKbps)
        }) ?? 20_000
        return .manual(nearest)
    }

    static func applyResolution(_ resolution: ResolutionPreset, to settings: inout StreamSettings) {
        let clamped = resolutions.contains(resolution) ? resolution : .p1080
        guard settings.resolution != clamped else { return }
        settings.resolution = clamped
        settings.resetBitrateToAutomatic()
    }

    static func applyFrameRate(_ fps: FrameRateOption, to settings: inout StreamSettings) {
        guard settings.fps != fps else { return }
        settings.fps = fps
        settings.resetBitrateToAutomatic()
    }

    static func applyBitrateChoice(_ choice: TVBitrateChoice, to settings: inout StreamSettings) {
        switch choice {
        case .automatic:
            settings.resetBitrateToAutomatic()
        case .manual(let kbps):
            settings.bitrateKbps = kbps
            settings.hasManualBitrateOverride = true
        }
    }

    static func dimensions(for settings: StreamSettings, nativeSize: CGSize) -> (width: Int, height: Int) {
        let preset = resolvedResolution(settings.resolution, nativeSize: nativeSize)
        return preset.dimensions(shape: .widescreen, nativeSize: nativeSize)
    }

    static func autoBitrateLabel(for settings: StreamSettings, nativeSize: CGSize) -> String {
        let dims = dimensions(for: settings, nativeSize: nativeSize)
        let kbps = StreamSettings.defaultBitrateKbps(
            width: dims.width,
            height: dims.height,
            fps: settings.fps.rawValue
        )
        return "Automatic (\(StreamSettings.formatBitrate(kbps: kbps)))"
    }
}
