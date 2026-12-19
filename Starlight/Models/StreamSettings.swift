import CoreGraphics
import Foundation

enum ResolutionPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case p360
    case p720
    case p1080
    case p1440
    case p4k
    case safeArea
    case fullNative
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .p360: return "360p"
        case .p720: return "720p"
        case .p1080: return "1080p"
        case .p1440: return "1440p"
        case .p4k: return "4K"
        case .safeArea: return "Safe Area"
        case .fullNative: return "Native"
        case .custom: return "Custom"
        }
    }

    func dimensions(
        nativeSize: CGSize,
        safeAreaSize: CGSize? = nil,
        customWidth: Int = 1920,
        customHeight: Int = 1080
    ) -> (width: Int, height: Int) {
        switch self {
        case .p360:
            return (640, 360)
        case .p720:
            return (1280, 720)
        case .p1080:
            return (1920, 1080)
        case .p1440:
            return (2560, 1440)
        case .p4k:
            return (3840, 2160)
        case .safeArea:
            return Self.evenLandscapeDimensions(for: safeAreaSize ?? nativeSize)
        case .fullNative:
            return Self.evenLandscapeDimensions(for: nativeSize)
        case .custom:
            let w = max(640, min(7680, customWidth)) & ~1
            let h = max(360, min(4320, customHeight)) & ~1
            return (w, h)
        }
    }

    private static func evenLandscapeDimensions(for size: CGSize) -> (width: Int, height: Int) {
        let longSide = max(Int(size.width.rounded()), Int(size.height.rounded()))
        let shortSide = min(Int(size.width.rounded()), Int(size.height.rounded()))
        // Encoders require even pixel dimensions.
        let evenWidth = max(640, longSide & ~1)
        let evenHeight = max(360, shortSide & ~1)
        return (evenWidth, evenHeight)
    }
}

enum FrameRateOption: Int, Codable, CaseIterable, Identifiable, Sendable {
    case fps30 = 30
    case fps60 = 60
    case fps120 = 120

    var id: Int { rawValue }

    var title: String {
        "\(rawValue) fps"
    }

    static func supported(maxDisplayFPS: Int) -> [FrameRateOption] {
        let filtered = allCases.filter { $0.rawValue <= max(30, maxDisplayFPS) }
        return filtered.isEmpty ? [.fps30, .fps60] : filtered
    }
}

enum VideoCodecPreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case h264
    case hevc
    case av1

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .h264: return "H.264"
        case .hevc: return "HEVC"
        case .av1: return "AV1"
        }
    }
}

enum FramePacingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case lowestLatency
    case smoothest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lowestLatency: return "Lowest Latency"
        case .smoothest: return "Smoothest Video"
        }
    }
}

enum VideoScalingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case fill
    case fit
    case stretch

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fill: return "Fill"
        case .fit: return "Fit"
        case .stretch: return "Stretch"
        }
    }
}

enum TouchInputMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case trackpad
    case direct

    var id: String { rawValue }

    var title: String {
        switch self {
        case .trackpad: return "Trackpad"
        case .direct: return "Touchscreen"
        }
    }
}

enum OnScreenControlsLevel: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    case auto
    case simple
    case full

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Off"
        case .auto: return "Auto"
        case .simple: return "Simple"
        case .full: return "Full"
        }
    }
}

enum AudioChannelConfiguration: String, Codable, CaseIterable, Identifiable, Sendable {
    case stereo
    case surround51
    case surround71

    var id: String { rawValue }

    var title: String {
        switch self {
        case .stereo: return "Stereo"
        case .surround51: return "5.1 Surround"
        case .surround71: return "7.1 Surround"
        }
    }

    var channelCount: Int {
        switch self {
        case .stereo: return 2
        case .surround51: return 6
        case .surround71: return 8
        }
    }

    var channelMask: Int32 {
        switch self {
        case .stereo: return 0x3
        case .surround51: return 0x3F
        case .surround71: return 0x63F
        }
    }

    var moonlightAudioConfiguration: Int32 {
        (channelMask << 16) | (Int32(channelCount) << 8) | 0xCA
    }

    var surroundAudioInfoParameter: Int32 {
        (channelMask << 16) | Int32(channelCount)
    }
}

struct StreamSettings: Codable, Equatable, Sendable {
    var resolution: ResolutionPreset
    var customWidth: Int
    var customHeight: Int
    var fps: FrameRateOption
    var bitrateKbps: Int
    var codec: VideoCodecPreference
    var enableHDR: Bool
    var framePacing: FramePacingMode
    var videoScaling: VideoScalingMode
    var touchMode: TouchInputMode
    var onScreenControls: OnScreenControlsLevel
    var multiController: Bool
    var swapABXYButtons: Bool
    var optimizeGameSettings: Bool
    var playAudioOnPC: Bool
    var audioChannels: AudioChannelConfiguration
    var showStatsOverlay: Bool

    static let bitrateStepsKbps: [Int] = [
        500, 1_000, 1_500, 2_000, 2_500, 3_000, 4_000, 5_000,
        6_000, 7_000, 8_000, 9_000, 10_000, 12_000, 15_000, 18_000,
        20_000, 30_000, 40_000, 50_000, 60_000, 70_000, 80_000,
        100_000, 120_000, 150_000
    ]

    static let minBitrateKbps = 500
    static let maxBitrateKbps = 150_000

    static let `default` = StreamSettings(
        resolution: .fullNative,
        customWidth: 1920,
        customHeight: 1080,
        fps: .fps60,
        bitrateKbps: 20_000,
        codec: .auto,
        enableHDR: false,
        framePacing: .lowestLatency,
        videoScaling: .fill,
        touchMode: .trackpad,
        onScreenControls: .auto,
        multiController: true,
        swapABXYButtons: false,
        optimizeGameSettings: true,
        playAudioOnPC: false,
        audioChannels: .stereo,
        showStatsOverlay: false
    )

    var bitrateMbps: Double {
        Double(bitrateKbps) / 1000.0
    }

    var formattedBitrate: String {
        if bitrateKbps < 1000 || bitrateKbps % 1000 != 0 {
            return String(format: "%.1f Mbps", bitrateMbps)
        }
        return "\(bitrateKbps / 1000) Mbps"
    }

    /// Computes Moonlight-equivalent automatic default bitrate (in kbps) from resolution and frame rate.
    static func defaultBitrateKbps(width: Int, height: Int, fps: Int) -> Int {
        let pixels = max(1, width * height)
        let baseAt60: Int
        switch pixels {
        case ..<(640 * 360 + 1):
            baseAt60 = 2_000
        case ..<(1280 * 720 + 1):
            baseAt60 = 10_000
        case ..<(1920 * 1080 + 1):
            baseAt60 = 20_000
        case ..<(2560 * 1440 + 1):
            baseAt60 = 40_000
        default:
            baseAt60 = 80_000
        }

        let scaled: Int
        if fps <= 30 {
            scaled = max(1_000, baseAt60 / 2)
        } else if fps >= 120 {
            scaled = min(maxBitrateKbps, Int(Double(baseAt60) * 1.5))
        } else {
            scaled = baseAt60
        }
        return nearestBitrateStep(for: scaled)
    }

    static func nearestBitrateStep(for kbps: Int) -> Int {
        bitrateStepsKbps.min(by: { abs($0 - kbps) < abs($1 - kbps) }) ?? 20_000
    }

    static func bitrateStepIndex(for kbps: Int) -> Int {
        for (index, step) in bitrateStepsKbps.enumerated() where kbps <= step {
            return index
        }
        return bitrateStepsKbps.count - 1
    }

    mutating func clamp() {
        bitrateKbps = min(max(bitrateKbps, Self.minBitrateKbps), Self.maxBitrateKbps)
        customWidth = max(640, min(7680, customWidth)) & ~1
        customHeight = max(360, min(4320, customHeight)) & ~1
    }
}

final class SettingsStore: @unchecked Sendable {
    static let settingsKey = "starlight.streamSettings.v2"
    static let hostsKey = "starlight.hosts.v1"
    static let hiddenAppsKey = "starlight.hiddenApps.v1"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func loadSettings() -> StreamSettings {
        guard let data = defaults.data(forKey: Self.settingsKey),
              var decoded = try? JSONDecoder().decode(StreamSettings.self, from: data) else {
            return .default
        }
        decoded.clamp()
        return decoded
    }

    func saveSettings(_ settings: StreamSettings) {
        var clamped = settings
        clamped.clamp()
        if let data = try? JSONEncoder().encode(clamped) {
            defaults.set(data, forKey: Self.settingsKey)
        }
    }

    func loadHosts() -> [Host] {
        guard let data = defaults.data(forKey: Self.hostsKey),
              let decoded = try? JSONDecoder().decode([Host].self, from: data) else {
            return []
        }
        return decoded
    }

    func saveHosts(_ hosts: [Host]) {
        if let data = try? JSONEncoder().encode(hosts) {
            defaults.set(data, forKey: Self.hostsKey)
        }
    }

    func loadHiddenApps() -> [UUID: Set<Int>] {
        guard let data = defaults.data(forKey: Self.hiddenAppsKey),
              let raw = try? JSONDecoder().decode([String: [Int]].self, from: data) else {
            return [:]
        }
        var mapped: [UUID: Set<Int>] = [:]
        for (key, ids) in raw {
            if let uuid = UUID(uuidString: key) {
                mapped[uuid] = Set(ids)
            }
        }
        return mapped
    }

    func saveHiddenApps(_ hidden: [UUID: Set<Int>]) {
        var raw: [String: [Int]] = [:]
        for (uuid, ids) in hidden where !ids.isEmpty {
            raw[uuid.uuidString] = Array(ids).sorted()
        }
        if let data = try? JSONEncoder().encode(raw) {
            defaults.set(data, forKey: Self.hiddenAppsKey)
        }
    }
}
